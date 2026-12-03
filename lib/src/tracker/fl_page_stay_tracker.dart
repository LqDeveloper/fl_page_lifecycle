import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';

import '../lifecycle/fl_lifecycle_guard.dart';
import '../lifecycle/fl_lifecycle_manager.dart';
import '../lifecycle/fl_route_traits.dart';
import 'fl_page_event.dart';
import 'fl_navigator_scope.dart';

/// 一次停留结束时，把它包装成事件。
@internal
typedef FlStayEventBuilder =
    FlPageStayEvent Function(
      DateTime startTime,
      Duration duration,
      FlPageStayEndReason reason,
    );

/// 停留事件的出口：有没有人在听、往哪发、路由怎么描述。
///
/// 由 `FlPageTracker` 在构造时接上（见 [FlPageStayTracker.outlet]）。计时器
/// 只认这三个函数，**不 import `fl_page_tracker.dart`**——依赖是单向的：
/// 统一出口知道计时器，计时器不知道统一出口。
@internal
typedef FlStayOutlet = ({
  bool Function() hasListener,
  void Function(FlPageStayEvent event) emit,
  FlRouteInfo Function(Route<dynamic> route) describeRoute,
});

/// 停留时长的计时器：记下每个页面「看得见」的起止，在结束时发出
/// [FlPageStayEvent]。
///
/// 一个页面看不看得见由三件事共同决定，任何一件变了都重新判定：
///
/// 1. **本层路由栈**：它上面有没有不透明的路由。栈的顺序由 `FlRouteObserver`
///    转来的 push / pop / remove / replace 还原，可见性从栈顶往下推一遍得出，
///    不存任何「谁盖住了谁」的中间状态，也就没有状态走散的可能；
/// 2. **外层环境**：嵌套 `Navigator` 的宿主路由是否被盖住（读 `Navigator` 所在
///    位置的 `TickerMode`——`Overlay` 会对被不透明路由盖住的条目关掉它），
///    以及它所在的容器子页是否是当前页（读最近一层 `FlPageIndexScope`）；
/// 3. **App 前后台**：`hidden` / `paused` / `detached` 算后台，见 [_watchForeground]。
///
/// 容器子页在此之上再叠一层它自己那个 Scope 的可见性。
///
/// ## 异常隔离
///
/// 每个入口都整段包在 [FlLifecycleGuard] 里：计时出了任何问题（包括
/// `routeNameResolver` / `routeKindResolver` 这类外部代码抛异常）都只上报、
/// 不外抛，路由通知、页面生命周期、页面切换事件照常进行。
///
/// 库内部使用，不属于公开 API。
@internal
final class FlPageStayTracker {
  FlPageStayTracker._();

  /// 全局唯一实例。
  static final FlPageStayTracker instance = FlPageStayTracker._();

  static const String _guardContext = '统计页面停留时长时';

  // ── 时钟 ───────────────────────────────────────────────────────────

  /// 替换用的时钟，见 `FlPageTracker.debugStayClock`。为 null 时用
  /// `DateTime.now()`。
  DateTime Function()? clock;

  /// 当前时刻。不另起计时器：一次停留只在开始和结束时各取一次时刻，
  /// 时长就是**结束时刻减开始时刻**。
  DateTime _now() => clock?.call() ?? DateTime.now();

  // ── 「同一轮」判定 ─────────────────────────────────────────────────

  /// 当前是第几轮同步调用。每开始一次停留就约一个微任务把它加一，于是
  /// 「开始与结束落在同一轮里」的停留能被认出来并丢掉：`popUntil` 路过的
  /// 中间页、`initialRoute` 一次生成的多级栈里被盖住的那几层，都是先露出、
  /// 同一次调用里又被盖住或移走，用户一帧都没看到。
  int _turn = 0;
  bool _turnBumpScheduled = false;

  _Stay _begin() {
    if (!_turnBumpScheduled) {
      _turnBumpScheduled = true;
      scheduleMicrotask(() {
        _turn++;
        _turnBumpScheduled = false;
      });
    }
    return _Stay(startTime: _now(), turn: _turn);
  }

  // ── 状态 ───────────────────────────────────────────────────────────

  /// 每个存活的 `Navigator` 一份。`Navigator` 销毁时不会通知 observer，
  /// 所以每次有路由事件进来都顺手清一遍已经卸载的（见 [_prune]）。
  final Map<NavigatorState, _NavStays> _navs = <NavigatorState, _NavStays>{};

  /// 路由 → 它的条目。弱引用：路由没人引用了条目跟着消失。
  ///
  /// 已经离栈的路由**有意留着条目**（标成 closed）：容器子页要靠它知道
  /// 「我的宿主路由已经没了」，查不到条目的路由会被当成没装 observer、恒可见。
  final Expando<_RouteStay> _routeEntries = Expando<_RouteStay>(
    'fl_page_stay_route',
  );

  /// 所有挂着的容器子页。
  final Set<FlStayPageHandle> _pages = <FlStayPageHandle>{};

  bool _background = false;
  StreamSubscription<AppLifecycleState>? _foregroundSubscription;

  // ── 开关 ───────────────────────────────────────────────────────────

  bool _enabled = true;

  /// 要不要计时，见 `FlPageTracker.stayEventsEnabled`。
  ///
  /// 关着的时候路由栈与可见性**照常记账**（都是几次赋值），只是谁都不计时；
  /// 所以重新打开时不必等下一次路由事件，当场就知道哪些页面正看得见。
  bool get enabled => _enabled;

  set enabled(bool value) {
    if (value == _enabled) {
      return;
    }
    _enabled = value;
    _guard(() {
      if (value) {
        // 此刻看得见的页面从现在开始算一次新的停留。
        _refreshAll(FlPageStayEndReason.hidden);
      } else {
        // 正在计时的直接丢弃：关掉就是不要这些数据了，不该再补发一批事件。
        _discardAll();
      }
    });
  }

  /// 把所有正在进行的停留作废，不发事件。
  void _discardAll() {
    for (final nav in _navs.values) {
      for (final entry in nav.stack) {
        entry.stay = null;
      }
    }
    for (final page in _pages) {
      page.stay = null;
    }
  }

  /// 停留事件发到哪。`FlPageTracker` 构造时设上；在那之前不会有任何订阅者
  /// （订阅必须经过它），所以为 null 时按「没人在听」处理。
  FlStayOutlet? outlet;

  // ── FlRouteObserver 的入口 ─────────────────────────────────────────

  /// [route] 进了栈，[previousRoute] 是它正下方那个。
  void routePushed(Route<dynamic> route, Route<dynamic>? previousRoute) {
    _guard(() {
      _prune();
      final navigator = route.navigator;
      if (navigator == null) {
        return;
      }
      final nav = _navOf(navigator);
      final entry = _entryFor(route, nav);
      entry.pushedAbove = previousRoute;
      nav.stack.remove(entry);
      nav.stack.insert(_insertIndex(nav, entry, previousRoute), entry);
      _refresh(nav);
    });
  }

  /// [route] 离了栈（pop / remove）。
  void routeGone(Route<dynamic> route) {
    _guard(() {
      _prune();
      final entry = _routeEntries[route];
      if (entry == null) {
        return;
      }
      _closeAndRefresh(entry);
    });
  }

  /// [oldRoute] 被 [newRoute] 换掉，新路由接手旧路由在栈里的位置。
  void routeReplaced(Route<dynamic>? newRoute, Route<dynamic>? oldRoute) {
    _guard(() {
      _prune();
      final oldEntry = oldRoute == null ? null : _routeEntries[oldRoute];
      _NavStays? nav = oldEntry?.nav;
      try {
        if (newRoute != null && newRoute.navigator != null) {
          nav = _navOf(newRoute.navigator!);
          final entry = _entryFor(newRoute, nav);
          entry.pushedAbove = oldEntry?.pushedAbove;
          nav.stack.remove(entry);
          final oldIndex = oldEntry == null ? -1 : nav.stack.indexOf(oldEntry);
          if (oldIndex == -1 || newRoute.isCurrent) {
            nav.stack.add(entry);
          } else {
            nav.stack.insert(oldIndex, entry);
          }
        }
      } finally {
        // 新路由登记失败也要把旧路由关掉：它已经离栈了，条目不能留在表里
        // 继续抓着它。
        if (oldEntry != null) {
          _close(oldEntry);
        }
        _refresh(nav, closedRoute: oldRoute);
      }
    });
  }

  // ── FlPageIndexScope 的入口 ────────────────────────────────────────

  /// 登记一个容器子页，返回它的计时句柄。
  ///
  /// [isVisible] 是它自己那个 Scope 已提交的可见性，[route] 是它所在的路由，
  /// 两者任何一个变了都要调一次 [FlStayPageHandle.refresh]。
  FlStayPageHandle attachPage({
    required bool Function() isVisible,
    required Route<dynamic>? Function() route,
    required FlStayEventBuilder build,
  }) {
    final handle = FlStayPageHandle._(this, isVisible, route, build);
    _guard(() {
      _pages.add(handle);
      _watchForeground();
    });
    return handle;
  }

  // ── 内部 ───────────────────────────────────────────────────────────

  static void _guard(VoidCallback body) =>
      FlLifecycleGuard.run(body, context: _guardContext);

  _NavStays _navOf(NavigatorState navigator) {
    final nav = _navs[navigator] ??= _NavStays(navigator, this);
    if (!nav.ambientResolved) {
      // 单独兜住：解析失败只是这一次按「外层可见」算、下次再试，不该让调用方
      // 正在做的记账（登记新路由、关掉旧路由）跟着中断。
      _guard(() => _resolveAmbient(nav));
    }
    _watchForeground();
    return nav;
  }

  /// 订阅 [nav] 的外层环境。两处查找都**不建立依赖**——`Navigator` 不该因为
  /// 本库在看它的环境而多出任何重建。
  ///
  /// 失败（上下文此刻不可用）就留到下一次路由事件再试，期间按「外层可见」算。
  void _resolveAmbient(_NavStays nav) {
    // 先判再取：`State.context` 在已卸载的 State 上自己就会抛。
    final navigator = nav.navigator;
    if (!navigator.mounted) {
      return;
    }
    final context = navigator.context;
    // 上一次若解析到一半就抛了异常，先把当时挂上的监听摘掉，免得这次重复挂。
    nav.dispose();
    // 两个都查到了再挂监听：查找是会失败的那一步，挂监听之前不留任何状态。
    final tickerMode = TickerMode.getValuesNotifier(context);
    // 外层 Scope 与路由的 `path` 共用一份解析结果，见 [FlNavigatorScopes.resolve]。
    final scope = FlNavigatorScopes.instance.resolve(navigator);
    tickerMode.addListener(nav.handleAmbientChanged);
    nav.tickerMode = tickerMode;
    scope?.listenable.addListener(nav.handleAmbientChanged);
    nav.scope = scope;
    nav.ambientResolved = true;
  }

  _RouteStay _entryFor(Route<dynamic> route, _NavStays nav) {
    final existing = _routeEntries[route];
    if (existing != null && identical(existing.nav, nav)) {
      existing.closed = false;
      return existing;
    }
    final entry = _RouteStay(route, nav);
    _routeEntries[route] = entry;
    // `Navigator` 整个被销毁时（嵌套栈所在的页面被关掉、tab 内容被换掉），
    // 栈里的路由不会收到 pop / remove，只有这个 future 会完成——它在
    // `TransitionRoute.dispose` 里完成，覆盖所有离场方式。
    if (route is TransitionRoute) {
      unawaited(
        route.completed.whenComplete(() => _guard(() => _routeDisposed(entry))),
      );
    }
    return entry;
  }

  void _routeDisposed(_RouteStay entry) {
    // 路由是随整个 `Navigator` 一起销毁的话，这里是唯一的通知：顺手把那个
    // `Navigator` 的记录与环境监听清掉，不必等下一次路由事件。本回调在路由
    // `dispose` 之后的微任务里执行，此时 `navigator.mounted` 已经是 false。
    _prune();
    if (entry.closed) {
      return;
    }
    _closeAndRefresh(entry);
  }

  /// 新路由该插在栈的哪个位置。
  ///
  /// 绝大多数时候就是栈顶；不是栈顶的两种情况是 `initialRoute` 一次生成多级栈
  /// （通知按顺序逐个到达，除了最后一个都不是栈顶），以及 `pages` API 往栈中间
  /// 插页。位置优先按「它正下方是谁」定，那个还没登记时按「谁记着自己在它
  /// 正上方」定。
  int _insertIndex(
    _NavStays nav,
    _RouteStay entry,
    Route<dynamic>? previousRoute,
  ) {
    final stack = nav.stack;
    if (entry.route.isCurrent) {
      return stack.length;
    }
    if (previousRoute == null) {
      return 0;
    }
    final below = stack.indexWhere((e) => identical(e.route, previousRoute));
    if (below != -1) {
      return below + 1;
    }
    final above = stack.indexWhere(
      (e) => identical(e.pushedAbove, entry.route),
    );
    return above == -1 ? stack.length : above;
  }

  void _close(_RouteStay entry) {
    entry.closed = true;
    entry.localVisible = false;
    entry.nav.stack.remove(entry);
    // `pushedAbove` 只在通知乱序到达时用来定位（见 [_insertIndex]），离栈后
    // 两头都要断开：否则留在栈里的上层条目会一直抓着这个已销毁的路由，
    // 它自己的条目又抓着更下面那个，清一次栈就多挂一串。
    entry.pushedAbove = null;
    for (final other in entry.nav.stack) {
      if (identical(other.pushedAbove, entry.route)) {
        other.pushedAbove = null;
      }
    }
    _end(entry, FlPageStayEndReason.closed);
  }

  /// 关掉 [entry]，再让同一个栈里的其他路由与所有容器子页跟着重新判定。
  void _closeAndRefresh(_RouteStay entry) {
    _close(entry);
    _refresh(entry.nav, closedRoute: entry.route);
  }

  /// 路由栈或外层环境变了：[nav] 里的路由与全部容器子页重新判定一遍。
  ///
  /// [closedRoute] 是这次被关掉的路由，它里面的子页以 closed 结束。
  void _refresh(_NavStays? nav, {Route<dynamic>? closedRoute}) {
    if (nav != null) {
      // 这一个栈推不出来，不该让容器子页跟着不刷新。
      _guard(() => _refreshNav(nav));
    }
    _refreshPages(closedRoute: closedRoute);
  }

  /// 按栈的顺序重新推一遍 [nav] 里每个路由看不看得见，再同步计时。
  void _refreshNav(
    _NavStays nav, {
    FlPageStayEndReason reason = FlPageStayEndReason.hidden,
  }) {
    final stack = nav.stack;
    // 自愈：漏掉通知的路由（已经销毁却还在栈里）清掉；`Navigator` 认定的
    // 栈顶若不在本表的顶上（`pages` API 重排），把它挪上去。
    for (final entry
        in stack.where((e) => e.route.navigator == null).toList()) {
      _close(entry);
    }
    final top = stack.indexWhere((e) => e.route.isCurrent);
    if (top != -1 && top != stack.length - 1) {
      stack.add(stack.removeAt(top));
    }
    var visible = true;
    for (var i = stack.length - 1; i >= 0; i--) {
      final entry = stack[i];
      entry.localVisible = visible;
      if (!flRouteKeepsBelowVisible(entry.route)) {
        visible = false;
      }
    }
    for (final entry in stack.toList()) {
      _sync(entry, reason);
    }
  }

  void _refreshPages({
    Route<dynamic>? closedRoute,
    FlPageStayEndReason reason = FlPageStayEndReason.hidden,
  }) {
    for (final page in _pages.toList()) {
      // 连「它在哪个路由里」的取值一起放进保护里：那是子页自己的回调。
      _guard(
        () => _sync(
          page,
          closedRoute != null && identical(page._route(), closedRoute)
              ? FlPageStayEndReason.closed
              : reason,
        ),
      );
    }
  }

  void _refreshAll(FlPageStayEndReason reason) {
    for (final nav in _navs.values.toList()) {
      // 逐个兜住：一个 `Navigator` 出问题，其余的照样要跟着前后台刷新。
      _guard(() => _refreshNav(nav, reason: reason));
    }
    _refreshPages(reason: reason);
  }

  /// [route] 此刻看不看得见。不在任何路由里、或所在的 `Navigator` 没有注册
  /// `FlRouteObserver`（查不到条目）时按可见算。
  bool _routeVisible(Route<dynamic>? route) {
    if (route == null) {
      return true;
    }
    final entry = _routeEntries[route];
    return entry == null || entry.visible;
  }

  /// 让 [target] 的计时与它当前的可见性一致。
  void _sync(_Tracked target, FlPageStayEndReason reason) {
    // 单个目标自己再包一层：一个页面的可见性判定抛了异常（它的回调是别的
    // 库里的代码），不该让同一批里排在它后面的页面跟着不计时。
    _guard(() {
      final wanted = _enabled && !_background && target.visible;
      if (wanted) {
        target.stay ??= _begin();
      } else {
        _end(target, reason);
      }
    });
  }

  void _end(_Tracked target, FlPageStayEndReason reason) {
    final stay = target.stay;
    if (stay == null) {
      return;
    }
    target.stay = null;
    if (stay.turn == _turn) {
      // 同一轮里露出又离开，见 [_turn]。
      return;
    }
    final outlet = this.outlet;
    if (outlet == null || !outlet.hasListener()) {
      return;
    }
    // 构造事件要调 `routeNameResolver` / `routeKindResolver`，那是外部代码。
    FlLifecycleGuard.run(() {
      // 时长 = 结束时刻 − 开始时刻。系统时间在停留期间被往回调过会得到负数，
      // 按 0 报，不把负的时长交给上报方。
      final elapsed = _now().difference(stay.startTime);
      outlet.emit(
        target.buildEvent(
          stay.startTime,
          elapsed.isNegative ? Duration.zero : elapsed,
          reason,
        ),
      );
    }, context: '构造页面停留事件时（routeNameResolver / routeKindResolver）');
  }

  /// 清掉已经卸载的 `Navigator`：结束它上面还在计时的停留，摘掉环境监听。
  void _prune() {
    for (final nav
        in _navs.values.where((n) => !n.navigator.mounted).toList()) {
      // 先移出再收尾：收尾出任何问题，这条记录（连同它抓着的 `NavigatorState`）
      // 也不会留在表里，更不会让调用方接下来的记账被跳过。
      _navs.remove(nav.navigator);
      for (final entry in nav.stack.toList()) {
        _guard(() => _close(entry));
      }
      nav.dispose();
    }
  }

  /// 开始跟着 App 的前后台走。
  ///
  /// 听的是**原始**生命周期流，而不是 `FlLifecycleManager.stream`：后者只在
  /// `paused` 时报后台，而 `paused` 只有 iOS / Android 会进——Web 的标签页切走、
  /// 桌面端的窗口最小化都停在 `hidden`，照那条流算，这两类平台上的停留永远
  /// 不会因为用户离开而结束。
  void _watchForeground() {
    if (_foregroundSubscription != null) {
      return;
    }
    // 订阅时 App 可能已经不在前台（后台拉起、引擎预热），先按当前状态定初值；
    // 流只报变化，不会替我们补这一次。
    _background =
        _isBackground(WidgetsBinding.instance.lifecycleState) ?? false;
    _foregroundSubscription = FlLifecycleManager.instance.lifecycle.listen(
      (state) => _guard(() {
        final background = _isBackground(state);
        if (background == null || background == _background) {
          return;
        }
        _background = background;
        _refreshAll(
          background
              ? FlPageStayEndReason.background
              : FlPageStayEndReason.hidden,
        );
      }),
    );
  }

  /// [state] 下用户还看不看得见 App：看不见才算后台。
  ///
  /// `hidden` 在 Web / 桌面端是终态，在移动端是进入 `paused` 前的过渡态，两边
  /// 都算后台。`inactive`（来电、下拉通知栏、多任务界面）是前台的瞬时中断，
  /// null 是平台还没上报过状态——这两种不下结论，返回 null 表示沿用之前的判断。
  static bool? _isBackground(AppLifecycleState? state) => switch (state) {
    AppLifecycleState.resumed => false,
    AppLifecycleState.hidden ||
    AppLifecycleState.paused ||
    AppLifecycleState.detached => true,
    AppLifecycleState.inactive || null => null,
  };

  /// 清空全部状态，复位时钟与开关，正在计时的停留直接丢弃。
  /// 见 `FlPageTracker.debugResetStays`。
  void reset() {
    _discardAll();
    for (final nav in _navs.values) {
      for (final entry in nav.stack) {
        entry.closed = true;
      }
      nav.dispose();
    }
    _navs.clear();
    _background = false;
    _enabled = true;
    clock = null;
    unawaited(_foregroundSubscription?.cancel());
    _foregroundSubscription = null;
  }
}

/// 一次正在进行的停留。
class _Stay {
  const _Stay({required this.startTime, required this.turn});

  final DateTime startTime;
  final int turn;
}

/// 能被计时的东西：一个路由，或一个容器子页。
abstract class _Tracked {
  _Stay? stay;

  /// 此刻看不看得见（不含 App 前后台，那一项由计时器统一叠加）。
  bool get visible;

  FlPageStayEvent buildEvent(
    DateTime startTime,
    Duration duration,
    FlPageStayEndReason reason,
  );
}

/// 一个 `Navigator` 的路由栈，以及它的外层环境。
class _NavStays {
  _NavStays(this.navigator, this._tracker);

  final NavigatorState navigator;
  final FlPageStayTracker _tracker;

  /// 底 → 顶。只含还在栈里的路由，正在播退场动画的不算。
  final List<_RouteStay> stack = <_RouteStay>[];

  bool ambientResolved = false;
  ValueListenable<TickerModeData>? tickerMode;
  FlScopeBinding? scope;

  /// 这个 `Navigator` 自己看不看得见：宿主路由没被不透明路由盖住，
  /// 且所在的容器子页是当前页。
  bool get ambientVisible =>
      (tickerMode?.value.enabled ?? true) && (scope?.isVisible() ?? true);

  void handleAmbientChanged() {
    FlPageStayTracker._guard(() => _tracker._refresh(this));
  }

  void dispose() {
    // 两个都是别人持有的 notifier，可能已经先一步 dispose 了。
    FlPageStayTracker._guard(
      () => tickerMode?.removeListener(handleAmbientChanged),
    );
    FlPageStayTracker._guard(
      () => scope?.listenable.removeListener(handleAmbientChanged),
    );
    tickerMode = null;
    scope = null;
    ambientResolved = false;
  }
}

class _RouteStay extends _Tracked {
  _RouteStay(this.route, this.nav);

  final Route<dynamic> route;
  final _NavStays nav;

  /// 进栈时它正下方的那个路由，用来在通知乱序到达时定位，见
  /// [FlPageStayTracker._insertIndex]。
  Route<dynamic>? pushedAbove;

  /// 本层路由栈里，它上面没有不透明的路由。
  bool localVisible = false;

  /// 已经离栈。
  bool closed = false;

  @override
  bool get visible => !closed && localVisible && nav.ambientVisible;

  @override
  FlPageStayEvent buildEvent(
    DateTime startTime,
    Duration duration,
    FlPageStayEndReason reason,
  ) => FlRouteStayEvent(
    // 走到这里说明出口已经接上：[FlPageStayTracker._end] 先确认过才来构造。
    route: nav._tracker.outlet!.describeRoute(route),
    duration: duration,
    startTime: startTime,
    reason: reason,
  );
}

/// 一个容器子页的计时句柄，由它的 `FlPageIndexScope` 持有。
///
/// 库内部使用，不属于公开 API。
@internal
final class FlStayPageHandle extends _Tracked {
  FlStayPageHandle._(this._tracker, this._isVisible, this._route, this._build);

  final FlPageStayTracker _tracker;
  final bool Function() _isVisible;
  final Route<dynamic>? Function() _route;
  final FlStayEventBuilder _build;
  bool _disposed = false;

  @override
  bool get visible =>
      !_disposed && _isVisible() && _tracker._routeVisible(_route());

  @override
  FlPageStayEvent buildEvent(
    DateTime startTime,
    Duration duration,
    FlPageStayEndReason reason,
  ) => _build(startTime, duration, reason);

  /// Scope 的可见性或所在路由变了：重新判定要不要计时。
  void refresh() {
    if (_disposed) {
      return;
    }
    _tracker._sync(this, FlPageStayEndReason.hidden);
  }

  /// Scope 销毁：结束还在计时的那一次。
  ///
  /// [switchedAway] 回答「本层此刻是不是已经翻到别的页了」。非 keep-alive 的
  /// `PageView` / `TabBarView` 翻走时，容器可能先回收旧页、翻页停稳后才提交
  /// 可见性，这时销毁的原因是被切走（hidden），不是页面被关掉（closed）。
  void dispose({required bool Function() switchedAway}) {
    // 先摘干净再做别的：[switchedAway] 会读到宿主的控制器，它抛异常也不能让
    // 这个句柄（连同它捕获的 `State`）留在全局集合里。
    _disposed = true;
    _tracker._pages.remove(this);
    FlPageStayTracker._guard(() {
      if (stay == null) {
        return;
      }
      var reason = FlPageStayEndReason.closed;
      try {
        if (switchedAway()) {
          reason = FlPageStayEndReason.hidden;
        }
      } finally {
        // 判定失败也要把这一次结束掉，原因按默认的 closed 记。
        _tracker._end(this, reason);
      }
    });
  }
}
