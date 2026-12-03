import 'dart:async';
import 'dart:collection';

import 'package:flutter/material.dart';

import 'package:meta/meta.dart';

import '../lifecycle/fl_lifecycle_guard.dart';
import '../lifecycle/fl_path.dart';
import '../lifecycle/fl_route_traits.dart';
import 'fl_change_outlet.dart';
import 'fl_index_page_tracking.dart';
import 'fl_navigator_scope.dart';
import 'fl_page_event.dart';
import 'fl_page_stay_tracker.dart';
import 'fl_route_tracking.dart';
import 'fl_tracker_hooks.dart';

/// 给路由起名字：返回 null 表示「我也不知道」。见 [FlPageTracker.routeNameResolver]。
typedef FlRouteNameResolver = String? Function(Route<dynamic> route);

/// 判断路由是哪一类页面：返回 null 表示交给内置规则。
/// 见 [FlPageTracker.routeKindResolver]。
typedef FlRouteKindResolver = FlPageKind? Function(Route<dynamic> route);

/// 页面事件的**统一出口**。两族事件都从这里出来：
///
/// - **页面切换**（[FlPageEvent]）：路由 push / pop / remove / replace（含
///   dialog、bottom sheet），以及 `PageView` / `TabBarView` / `IndexedStack` 的
///   换页，从 [events] 发出；
/// - **停留时长**（[FlPageStayEvent]）：普通页面、弹层、容器子页各自停留了多久，
///   用 [on] 订阅，见下面的「停留时长」一节。
///
/// ```dart
/// FlPageTracker.instance.events.listen((event) {
///   analytics.track('page_change', event.toMap());
/// });
/// ```
///
/// 路由名原样进入事件，`toMap()` 不做任何处理。路由名里可能带 query（深链、
/// Web 上的完整 location，如 `/reset?token=…`）时，在监听回调里先去掉再上报，
/// 例如 `Uri.tryParse(name)?.path`。路由节点的 `path` 由库拼好，其中的路由段
/// 已经去掉了 query / fragment，但路径里的用户标识（如 `/user/123`）仍是原样，
/// 上报前与 `name` 一起脱敏。`toMap()` 已经不含路由的 `arguments`。
///
/// 页面侧**不需要做任何事**：把 `FlRouteObserver` 挂到 `Navigator` 上就有路由
/// 事件，用 `FlPageIndexScope` 包了子页就有换页事件，不要求混入任何 mixin。
///
/// ## 名字从哪来
///
/// - 路由（含 dialog / bottom sheet）：`RouteSettings.name`。弹层用 Flutter 自带的
///   `routeSettings` 参数起名——
///   `showDialog(routeSettings: const RouteSettings(name: 'confirm'), ...)`；
///   没有名字的再问 [routeNameResolver]。
/// - 子页：`FlPageIndexScope` 的 `pageName`，没给时是 `容器类型_页码`
///   （如 `TabBarView_1`）。事件的 `path` 是路由 path 拼上子页的 path（没给就用名字）：`/home/TabBarView_1`。
///
/// ## 停留时长
///
/// ```dart
/// FlPageTracker.instance.on<FlPageStayEvent>().listen((event) {
///   analytics.track('page_stay', event.toMap()); // 含 durationMs / reason
/// });
/// ```
///
/// 每个页面每**看得见**一段时间就在结束时发一条：被不透明的页面盖住、容器翻到
/// 别的页、页面被关闭、App 退后台，都会结束当前这一次；重新露出来再开始下一次。
/// 被 dialog / bottom sheet 盖住不算离开。口径与触发条件见 [FlPageStayEvent]。
///
/// 只要其中一类就换 [on] 的类型参数：[FlPageRouteStayEvent]（普通页面）、
/// [FlPopupRouteStayEvent]（弹层）、[FlRouteStayEvent]（前两者）、
/// [FlPageIndexStayEvent]（容器子页）。
///
/// 计时与上报全程包在异常隔离里：`routeNameResolver` 这类外部代码抛异常只会
/// 丢掉那一条停留事件（异常照常上报给 `FlutterError`），不影响路由、页面生命
/// 周期，也不影响别的事件。
///
/// ## 开关
///
/// 两族事件各有一个开关，默认都开，可以随时分别打开和关闭：
///
/// ```dart
/// FlPageTracker.instance.changeEventsEnabled = false; // 不要页面切换事件
/// FlPageTracker.instance.stayEventsEnabled = false;   // 不要停留时长
/// ```
///
/// 关掉的那一族一条都不会出现在流上，另一族不受影响；页面生命周期回调
/// （`FlPageLifecycleMixin` 等）与两个开关都无关。细节见 [changeEventsEnabled]
/// 与 [stayEventsEnabled]。
///
/// ## 投递时机
///
/// [events] 是**异步**广播流，监听回调在微任务里执行，不会落在 `Navigator`
/// 整理路由栈或 `build` 的过程中，里面可以放心 `setState` 或再次导航。
///
/// 流**从不关闭**，生命周期与进程等长；订阅由持有 `StreamSubscription` 的一方
/// 自己取消。没有任何订阅者时，事件源连事件对象都不会构造。
class FlPageTracker {
  /// 全局唯一实例。
  static final FlPageTracker instance = FlPageTracker._();

  /// 返回 [instance]，`FlPageTracker()` 与 `FlPageTracker.instance`
  /// 拿到的是同一个对象。
  factory FlPageTracker() => instance;

  FlPageTracker._() {
    // 把停留计时器的出口接到本对象上。依赖只有这一个方向：计时器不 import
    // 本文件，它拿到的只是这三个函数。
    FlPageStayTracker.instance.outlet = (
      hasListener: () => _controller.hasListener,
      emit: emit,
      describeRoute: describeRoute,
    );
    // 把 tracker 接到生命周期代码留的挂载点上。生命周期那边不 import tracker
    // 的任何文件：路由观察者、`FlPageIndexScope`、页面 mixin 只认这三个钩子，
    // 没人挂时什么都不做——所以接入发生在这里，本对象第一次被用到的时候。
    assert(() {
      if (FlTrackerHooks.debugMissed) {
        debugPrint(
          '[page_lifecycle] FlPageTracker 第一次被用到时，已经有路由进了栈或容器'
          '子页挂载了。这些页面不会被跟踪：它们的停留时长、子页的换页事件都'
          '不会发出，之后新进栈的路由与新挂载的子页不受影响。\n'
          '请在 runApp 之前访问一次 FlPageTracker.instance（设 resolver、开始'
          '监听都算）。',
        );
      }
      return true;
    }());
    // 两个钩子实现拿到的只是这几个函数，不 import 本文件，见 [FlChangeOutlet]。
    final FlChangeOutlet outlet = (
      wantsChangeEvents: () => wantsChangeEvents,
      emit: emit,
      emitWithResult: emitWithResult,
      describeRoute: describeRoute,
    );
    FlTrackerHooks.route = FlRouteTracking(outlet);
    FlTrackerHooks.indexPage = (host) => FlIndexPageTracking(host, outlet);
    FlTrackerHooks.routeNameResolver = (route) =>
        routeNameResolver?.call(route);
  }

  /// **从不关闭**：这是全局单例，关掉它会让所有订阅者静默失效，
  /// 而 broadcast controller 只持有订阅者列表，关闭换不来任何内存收益。
  final StreamController<FlTrackEvent> _controller =
      StreamController<FlTrackEvent>.broadcast();

  /// 全部**页面切换**事件（[FlPageEvent]）。
  ///
  /// 不含停留时长：那是另一族事件，用 `on<FlPageStayEvent>()` 订阅；
  /// 两族都要用 `on<FlTrackEvent>()`。
  Stream<FlPageEvent> get events => on<FlPageEvent>();

  /// 只要某一类事件，[T] 选哪一层就收哪一类：
  ///
  /// ```dart
  /// // ── 页面切换 ──
  /// // 普通页面的 push / pop / remove / replace，不含弹层
  /// FlPageTracker.instance.on<FlPageRouteChangeEvent>().listen(...);
  /// // dialog、bottom sheet 等弹层的弹出与关闭
  /// FlPageTracker.instance.on<FlPopupRouteChangeEvent>().listen(...);
  /// // 上面两种都要
  /// FlPageTracker.instance.on<FlRouteChangeEvent>().listen(...);
  /// // PageView / TabBarView / IndexedStack 换页
  /// FlPageTracker.instance.on<FlPageIndexChangeEvent>().listen(...);
  /// // 全部页面切换，等同于 [events]
  /// FlPageTracker.instance.on<FlPageEvent>().listen(...);
  ///
  /// // ── 停留时长 ──
  /// // 普通页面停留了多久
  /// FlPageTracker.instance.on<FlPageRouteStayEvent>().listen(...);
  /// // dialog、bottom sheet 等弹层停留了多久
  /// FlPageTracker.instance.on<FlPopupRouteStayEvent>().listen(...);
  /// // 上面两种都要
  /// FlPageTracker.instance.on<FlRouteStayEvent>().listen(...);
  /// // PageView / TabBarView / IndexedStack 的子页停留了多久
  /// FlPageTracker.instance.on<FlPageIndexStayEvent>().listen(...);
  /// // 全部停留
  /// FlPageTracker.instance.on<FlPageStayEvent>().listen(...);
  ///
  /// // 切换与停留全都要
  /// FlPageTracker.instance.on<FlTrackEvent>().listen(...);
  /// ```
  Stream<T> on<T extends FlTrackEvent>() =>
      _controller.stream.where((event) => event is T).cast<T>();

  /// **页面切换**事件（[FlPageEvent]）的开关，默认开。
  ///
  /// 管的是这一整族：路由 push / pop / remove / replace（含 dialog、
  /// bottom sheet）与容器换页。关掉后它们一条都不会出现在流上——库不再构造
  /// 事件对象、不再调用 [routeNameResolver] / [routeKindResolver]，经 [emit]
  /// 手动发进来的切换事件也会被丢掉。
  ///
  /// 可以在运行中随时切换（例如跟着用户的隐私授权或远程配置走），立即生效；
  /// 关着的那段时间里发生的切换不会在重新打开后补发。
  ///
  /// 与 [stayEventsEnabled] 互相独立，也不影响页面生命周期回调。
  ///
  /// 只用停留时长、不用切换事件时建议关掉：「有没有订阅者」是按整条流算的，
  /// 不分事件族，开着的话每次切换仍会构造事件、调用 resolver，再被 [on] 滤掉。
  bool changeEventsEnabled = true;

  /// **停留时长**事件（[FlPageStayEvent]）的开关，默认开。
  ///
  /// 关掉后不再计时，也不再发出任何停留事件（经 [emit] 手动发进来的同样被
  /// 丢掉）。切换的那一刻：
  ///
  /// - **关**：正在进行的停留直接丢弃，**不会**补发一条事件；
  /// - **开**：此刻看得见的页面从这一刻起算一次新的停留，关着的那段时间
  ///   不计入。
  ///
  /// 与 [changeEventsEnabled] 互相独立，也不影响页面生命周期回调。
  ///
  /// 只用切换事件（如只订阅 [events]）、不用停留时长时建议关掉，理由同
  /// [changeEventsEnabled]：省掉计时、事件构造与 resolver 调用。
  bool get stayEventsEnabled => FlPageStayTracker.instance.enabled;

  set stayEventsEnabled(bool value) =>
      FlPageStayTracker.instance.enabled = value;

  /// 当前有没有订阅者。事件源据此跳过事件对象的构造。
  ///
  /// 库内部使用，不属于公开 API。
  @internal
  bool get hasListener => _controller.hasListener;

  /// 现在要不要构造页面切换事件：开关开着，并且有人在听。
  ///
  /// 库内部使用，不属于公开 API。
  @internal
  bool get wantsChangeEvents => changeEventsEnabled && _controller.hasListener;

  /// 路由没有 `RouteSettings.name` 时的兜底起名。
  ///
  /// 只在名字为 null 时被调用，例如给没起名的弹层一个统一的名字：
  ///
  /// ```dart
  /// FlPageTracker.instance.routeNameResolver =
  ///     (route) => route is PopupRoute ? 'popup:${route.runtimeType}' : null;
  /// ```
  ///
  /// 全局配置，应在 App 启动时设置一次。
  FlRouteNameResolver? routeNameResolver;

  /// 自定义路由的 [FlPageKind] 判定，优先于内置规则；返回 null 则走内置规则。
  ///
  /// 内置规则只认识 Flutter 自带的路由类型，第三方弹层（例如以 `PageRoute`
  /// 实现的底部弹层）需要在这里指认：
  ///
  /// ```dart
  /// FlPageTracker.instance.routeKindResolver =
  ///     (route) => route is ModalSheetRoute ? FlPageKind.bottomSheet : null;
  /// ```
  ///
  /// 全局配置，应在 App 启动时设置一次。只影响事件里的 `kind`，
  /// **不改变**页面生命周期（pause 还是 stop 仍由路由是否不透明决定）。
  FlRouteKindResolver? routeKindResolver;

  /// 把 [routeNameResolver] 与 [routeKindResolver] 复位为 null。**仅供测试隔离使用。**
  ///
  /// 两个 resolver 挂在全局单例上，一个用例设了不复位，会原样带进后面的用例。
  /// 在 `tearDown` 里调一次即可。生产代码不要调：resolver 应在 App 启动时设一次，
  /// 运行中途改动会让之后的事件与之前的口径不一致。
  @visibleForTesting
  void debugResetResolvers() {
    routeNameResolver = null;
    routeKindResolver = null;
  }

  /// 停留时长用的时钟。**仅供测试使用**：给一个可控的时间源，停留事件的
  /// `duration` / `startTime` 就都按它算，不必真的等待。
  ///
  /// ```dart
  /// var now = DateTime(2026);
  /// FlPageTracker.instance.debugStayClock = () => now;
  /// // ... 页面露出来 ...
  /// now = now.add(const Duration(seconds: 3));
  /// // ... 页面离开：收到 duration 为 3 秒的停留事件 ...
  /// ```
  ///
  /// 为 null（默认）时用 `DateTime.now()`。时长是结束时刻减开始时刻，两个时刻
  /// 都取自这个时钟。
  @visibleForTesting
  DateTime Function()? get debugStayClock => FlPageStayTracker.instance.clock;

  @visibleForTesting
  set debugStayClock(DateTime Function()? value) =>
      FlPageStayTracker.instance.clock = value;

  /// 清空停留计时的全部状态，并把 [debugStayClock] 与 [stayEventsEnabled] 复位。
  /// **仅供测试隔离使用。**
  ///
  /// 正在计时的停留会被直接丢弃（不发事件）。计时状态挂在全局单例上，在
  /// `setUp` / `tearDown` 里调一次可以让每个用例互不影响。
  @visibleForTesting
  void debugResetStays() {
    FlPageStayTracker.instance.reset();
  }

  /// 给 [route] 拍一张快照：名字、参数、类别。
  ///
  /// 内置的类别判定：
  ///
  /// | 路由 | [FlPageKind] |
  /// |---|---|
  /// | `ModalBottomSheetRoute` | `bottomSheet` |
  /// | `RawDialogRoute`（含 `DialogRoute` / `CupertinoDialogRoute`） | `dialog` |
  /// | 其余 `PopupRoute` | `popup` |
  /// | 非 `PopupRoute` 但 `opaque: false` | `overlay` |
  /// | 其余 | `page` |
  ///
  /// `path` 是路由的标识：路由名，tab 内独立路由栈里的路由再拼到外层子页的 path
  /// 后面（`/home/feed` + `/detail`）。
  ///
  /// [page] 是要补到这个路由上的子页的 path（已经是完整的，如 `/home/trade`），
  /// 只有路由切换事件会给，给哪个由 `FlNavigationSource` 决定。停留事件与换页
  /// 事件里的路由不补子页：它们覆盖的是一段时间或另有自己的 `path`，补上某
  /// 一刻的子页反而会误导。
  ///
  /// 库内部使用，不属于公开 API。
  @internal
  FlRouteInfo describeRoute(Route<dynamic> route, {String? page}) {
    final name = FlTrackerHooks.routeNameOf(route);
    // 路由没有名字时 path 一律为 null：不借用外层 tab 的 path（否则嵌套栈里
    // 没起名的弹窗会和栈的根页面同一个 path），也不补子页（否则只剩一个裸的
    // 子 path，如 `/a`，和真正叫 `/a` 的路由分不出来）。
    // 路由段去掉 query / fragment 再拼，见 [FlPath.ofRoute]。
    final routePath = FlPath.ofRoute(name);
    final ownPath = routePath == null
        ? null
        : FlPath.join(FlNavigatorScopes.instance.outerPathOf(route), routePath);
    return FlRouteInfo(
      kind: routeKindResolver?.call(route) ?? _builtInKindOf(route),
      name: name,
      arguments: route.settings.arguments,
      path: ownPath == null ? null : page ?? ownPath,
    );
  }

  static FlPageKind _builtInKindOf(Route<dynamic> route) {
    if (route is ModalBottomSheetRoute) {
      return FlPageKind.bottomSheet;
    }
    if (route is RawDialogRoute) {
      return FlPageKind.dialog;
    }
    if (route is PopupRoute) {
      return FlPageKind.popup;
    }
    if (flRouteKeepsBelowVisible(route)) {
      return FlPageKind.overlay;
    }
    return FlPageKind.page;
  }

  /// 把 [event] 发到本出口上。
  ///
  /// 库内部的事件源（`FlRouteObserver`、`FlPageIndexScope`）走的就是它。
  /// 包外用它把**不走 `Navigator` 的弹层**并进同一个出口，监听端无需区分来源：
  ///
  /// ```dart
  /// // 弹出
  /// FlPageTracker.instance.emit(
  ///   FlRouteChangeEvent(
  ///     action: FlRouteAction.push,
  ///     route: FlRouteInfo(kind: FlPageKind.dialog, name: 'smart_dialog'),
  ///   ),
  /// );
  /// // 关闭时把停留时长也报上来（这类弹层库不知道，要自己计时）
  /// FlPageTracker.instance.emit(
  ///   FlRouteStayEvent(
  ///     route: FlRouteInfo(kind: FlPageKind.dialog, name: 'smart_dialog'),
  ///     duration: stopwatch.elapsed,
  ///   ),
  /// );
  /// ```
  ///
  /// 同样受开关管：[event] 所属的那一族关着时（[changeEventsEnabled] /
  /// [stayEventsEnabled]），这次调用什么都不做。
  ///
  /// 事件按调用的先后进流。前面若有 pop / remove / replace 事件还在等离开的
  /// 路由带出返回值（见 [FlRouteChangeEvent.result]），[event] 会排在它后面，
  /// 最多晚一个微任务；监听者本来就在微任务里收到事件，通常感觉不到。
  void emit(FlTrackEvent event) {
    final enabled = switch (event) {
      FlPageEvent() => changeEventsEnabled,
      FlPageStayEvent() => stayEventsEnabled,
    };
    if (!enabled) {
      return;
    }
    if (_outbox.isEmpty) {
      _controller.add(event);
    } else {
      // 前面还有事件在等返回值，排到它后面，保持发生的先后顺序。
      _outbox.add(_Pending.ready(event));
    }
  }

  /// 还没轮到发出的事件，按发生的先后排着。
  ///
  /// 只有 [emitWithResult] 会让它非空：路由的返回值要等 `popped` 完成才拿得到，
  /// 在那之前发生的事件都排在它后面，免得一次 pop 的停留事件跑到它的切换事件
  /// 前面去。
  final Queue<_Pending> _outbox = ListQueue<_Pending>();

  /// 等 [route] 的返回值到了再发出 [build] 构造的事件，顺序与调用先后一致。
  ///
  /// `Navigator` 在通知 observer 之前已经让离开的路由完成了 `popped`，返回值
  /// 在下一个微任务里就到，所以事件只是晚一个微任务（监听者本来就在微任务里
  /// 收到事件，感觉不到差别）。以防万一，同一轮微任务末尾还没拿到就按 null
  /// 发出，任何情况下都不会卡住后面的事件。
  ///
  /// [build] 里不要再调外部代码（resolver 之类）：调用方应在调用本方法之前把
  /// 路由的描述准备好，这里只负责把返回值填进去。
  ///
  /// 库内部使用，不属于公开 API。
  @internal
  void emitWithResult(
    Route<dynamic> route,
    FlTrackEvent Function(Object? result) build,
  ) {
    final slot = _Pending.waiting();
    _outbox.add(slot);
    void settle(Object? result) {
      if (slot.settled) {
        return;
      }
      slot.settled = true;
      // 构造失败只上报，这一格留空跳过，不挡住排在后面的事件。
      FlLifecycleGuard.run(
        () => slot.event = build(result),
        context: '构造带返回值的路由切换事件时',
      );
      _flushOutbox();
    }

    unawaited(
      route.popped.then<void>(settle, onError: (Object _) => settle(null)),
    );
    // `popped` 已经完成（或已排好完成）时，上面的回调先于这个微任务执行。
    scheduleMicrotask(() => settle(null));
  }

  void _flushOutbox() {
    while (_outbox.isNotEmpty && _outbox.first.settled) {
      final event = _outbox.removeFirst().event;
      if (event != null) {
        _controller.add(event);
      }
    }
  }
}

/// [FlPageTracker._outbox] 里的一格：一个事件，或一个还在等返回值的位置。
///
/// 两种状态各用一个构造创建，不靠字段默认值区分：新建等待格时忘了标
/// 「未就绪」，它就会被当成空格跳过，那个事件静默丢失。
final class _Pending {
  /// 已经可以发出的事件（经 [FlPageTracker.emit] 进来、排在等待格后面的）。
  _Pending.ready(FlTrackEvent this.event) : settled = true;

  /// 还在等返回值的位置，由 [FlPageTracker.emitWithResult] 创建。
  _Pending.waiting() : settled = false;

  /// 构造出来的事件；构造失败时为 null，这一格直接跳过。
  FlTrackEvent? event;

  /// 是否已经可以发出。
  bool settled;
}
