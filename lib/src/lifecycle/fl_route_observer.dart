import 'package:flutter/material.dart';

import 'package:meta/meta.dart';

import '../tracker/fl_tracker_hooks.dart';
import 'fl_lifecycle_guard.dart';
import 'fl_route_traits.dart';
import 'lifecycle_route_aware.dart';

/// 把 `Navigator` 的路由变化翻译成页面的 start / resume / pause / stop。
///
/// **必须注册到 `Navigator` 上**，否则本库的路由生命周期事件全部收不到，
/// 且不会有任何报错（debug 下会 `debugPrint` 提示一次）：
///
/// ```dart
/// MaterialApp(
///   navigatorObservers: [FlRouteObserver.instance],
///   // ...
/// )
/// ```
///
/// 本类是**单例**，因此只能挂在一个 `Navigator` 上。App 里存在多个同时存活的
/// `Navigator`（go_router 的 `ShellRoute`、tab 内独立栈等）时，根 `Navigator`
/// 用它，其余每一个各挂一个 `FlRouteObserverProxy`（见
/// `fl_route_observer_proxy.dart`）——那里有原因与各框架的写法。
///
/// 这里有意写成代码块而不是 dartdoc 链接：本文件不 import 那个文件，
/// 依赖方向只有 proxy → observer 一条，不成环。
///
/// 转场动画回调（`onPageEnterAnimationEnd` 等）不受影响，它们直接监听
/// `ModalRoute.animation`。
///
/// 语义上的两个要点：
///
/// - **弹窗只 pause 不 stop**：上层 push 的是 `PopupRoute`（dialog /
///   bottomSheet / PopupMenu）或非不透明路由（`opaque: false`，如部分第三方
///   底部弹层）时，下方页面依然可见，因此只发 pause；关闭时只发 resume。
///   上层是不透明的普通路由才走 stop / start。
/// - **只通知真正露出来的页面**：`pushAndRemoveUntil` / `popUntil` 的
///   `previousRoute` 常常仍被别的路由盖着，这类情况不会发出虚假的 start。
class FlRouteObserver extends NavigatorObserver {
  /// 全局唯一实例，注册到 `navigatorObservers` 时用它。
  static final FlRouteObserver instance = FlRouteObserver._();

  /// 返回 [instance]，`FlRouteObserver()` 与 `FlRouteObserver.instance`
  /// 拿到的是同一个对象。
  factory FlRouteObserver() => instance;

  FlRouteObserver._();

  /// 路由 → 该路由上的订阅者。
  ///
  /// 用 [Expando] 而不是 `Map`：键是**弱引用**。正常情况下条目由
  /// [unsubscribe]（宿主 `dispose`）或路由出栈删掉，`Map` 也够用；但宿主的
  /// `dispose` 若在调用 `super.dispose()` 之前抛了异常，退订就不会执行——而路由
  /// 又没有经过 pop / remove 就结束了（嵌套 `Navigator` 被移除、整棵子树被替换）
  /// 时，`Map` 会让这个全局单例永久留住那个路由和它上面的整个页面。
  ///
  /// `Expando` 的条目在路由本身不再被引用时随之回收（值里存的是宿主 `State`，
  /// 它经由自己的路由委托反过来引用路由，也不会让路由存活），这条路径就不再泄漏。所有操作本来都是按路由查找，
  /// 不需要遍历整张表，因此换成 `Expando` 没有功能上的损失。
  final Expando<Set<LifecycleRouteAware>> _listeners =
      Expando<Set<LifecycleRouteAware>>('fl_route_observer_listeners');

  Set<LifecycleRouteAware>? _subscribersOf(Route<dynamic>? route) =>
      route == null ? null : _listeners[route];

  /// 让 [routeAware] 开始接收 [route] 上的路由事件。
  ///
  /// 由 `FlPageRouteDelegate` 在页面首次 `didChangeDependencies` 时调用，
  /// [routeAware] 就是宿主 `State` 本身；
  /// 同一个路由可以有多个订阅者（一个页面里放了多个 `FlPageLifecycleView` 时）。
  /// 应与 [unsubscribe] 配对；漏了退订时，条目会在路由不再被引用后自动回收，
  /// 见 [_listeners]。
  @internal
  void subscribe(ModalRoute route, LifecycleRouteAware routeAware) {
    (_listeners[route] ??= <LifecycleRouteAware>{}).add(routeAware);
  }

  /// 取消 [routeAware] 在 [route] 上的订阅。
  ///
  /// 订阅方自己知道挂在哪个路由上（`FlPageRouteDelegate._modalRoute`），
  /// 因此这里按 key 直接删，不遍历整张表——页面销毁是高频操作，而一个页面里
  /// 可能同时存在多个订阅者（如多个 `FlPageLifecycleView`），它们会在同一帧集中销毁。
  ///
  /// [route] 已经被 pop / remove 时表内早已没有对应条目，此时是空操作。
  @internal
  void unsubscribe(ModalRoute route, LifecycleRouteAware routeAware) {
    final subscribers = _listeners[route];
    if (subscribers == null) {
      return;
    }
    subscribers.remove(routeAware);
    if (subscribers.isEmpty) {
      _listeners[route] = null;
    }
  }

  /// [route] 离开了栈：通知它自己的订阅者 stop，并在 [previousRoute] 真的因此
  /// 露出来时通知那一层。
  ///
  /// `didPop` / `didRemove` / `didReplace` 三处共用同一段逻辑。**必须合并**：
  /// 这三处原本是互相复制的，`didRemove` 曾经漏掉了下面的弹窗分支，导致
  /// `removeRoute` 移除弹窗后下方页面永久停在 paused——同一个分支不该有三份
  /// 各自演化的拷贝。
  ///
  /// [isPopup] 为 true（被移除的是 `PopupRoute`）时，下方页面只发 resume 不发
  /// start：它被弹窗盖住时只收到过 pause、从未 stop，宿主的 `isAppeared` 仍是
  /// true，此刻发 start 会被幂等判断整条吃掉，页面就再也收不到 resume。
  void _handleRouteGone(
    Route<dynamic> route,
    Route<dynamic>? previousRoute, {
    required bool isPopup,
  }) {
    // remove route atomically: 通知后不再持有已离栈的 route
    final subscribers = _listeners[route]?.toList();
    _listeners[route] = null;
    if (subscribers != null) {
      for (final routeAware in subscribers) {
        // 逐个 guard：同一个路由上可能挂着多个订阅者（页面里放了多个
        // `FlPageLifecycleView`），其中一个抛异常不该让后面的收不到事件。
        FlLifecycleGuard.run(routeAware.routePageStop);
      }
    }

    // previousRoute 只是「被移除者在栈中的下一个」，不等于新的栈顶：
    // popUntil 连续 pop 时中间那些转瞬又被 pop，pushAndRemoveUntil 逐个 remove
    // 时 previousRoute 仍被新路由盖着。见 [_didBecomeVisible]。
    if (!_didBecomeVisible(previousRoute)) {
      return;
    }
    final previousSubscribers = _subscribersOf(previousRoute)?.toList();
    if (previousSubscribers != null) {
      for (final routeAware in previousSubscribers) {
        // 同上，且这里还跨页面：上层页面的回调抛异常不该让下层页面收不到
        // start / resume——那会让它永久停在 stopped，且没有任何补发路径。
        FlLifecycleGuard.run(
          isPopup ? routeAware.routePageResume : routeAware.routePageStart,
        );
      }
    }
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    super.didPop(route, previousRoute);
    _handleRouteGone(
      route,
      previousRoute,
      isPopup: flRouteKeepsBelowVisible(route),
    );
    // 钩子排在生命周期分发**之后**，每个回调只调一次。本类不知道钩子后面是
    // 什么（统一上报在 tracker 里，由它自己挂上来），没人挂就什么都不做。
    FlTrackerHooks.route?.didPop(
      route,
      previousRoute,
      revealed: _didBecomeVisible(previousRoute),
    );
  }

  /// [route] 是不是**真的**因为上面那个消失而露了出来。
  ///
  /// `didPop` / `didRemove` 的 `previousRoute` 只是「被移除者在栈中的下一个」，
  /// 并不等于「新的栈顶」。两种常见情况下它仍被别的路由盖着：
  ///
  /// - `pushAndRemoveUntil`：新路由先 push 到顶，再逐个 remove 下面的旧路由，
  ///   每次 remove 的 previousRoute 都还在新路由底下；
  /// - `popUntil`：连续 pop 多个，中间几个的 previousRoute 转瞬又被 pop 掉。
  ///
  /// 不加这个判断，被盖住的页面会收到虚假的 start / resume，而且不会有配对的
  /// stop 来纠正——曝光埋点会把一个从没露面的页面记成可见。
  ///
  /// 用 `Route.isCurrent` 判定是安全的：`Navigator` 在 `_flushHistoryUpdates`
  /// 把整个历史整理完之后才 `_flushObserverNotifications`，此刻被 pop / remove
  /// 的条目已经进入 `popping` / `removing`，不再算 present，所以正常 pop 时
  /// 下面那个就是最后一个 present 项，判定为 true，不会被误伤。
  static bool _didBecomeVisible(Route<dynamic>? previousRoute) =>
      previousRoute?.isCurrent ?? false;

  @override
  void didRemove(Route route, Route? previousRoute) {
    super.didRemove(route, previousRoute);
    _handleRouteGone(
      route,
      previousRoute,
      isPopup: flRouteKeepsBelowVisible(route),
    );
    FlTrackerHooks.route?.didRemove(
      route,
      previousRoute,
      revealed: _didBecomeVisible(previousRoute),
    );
  }

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    super.didPush(route, previousRoute);
    final previousSubscribers = _subscribersOf(previousRoute)?.toList();
    final isPopup = flRouteKeepsBelowVisible(route);
    if (previousSubscribers != null) {
      for (final routeAware in previousSubscribers) {
        FlLifecycleGuard.run(
          isPopup ? routeAware.routePagePause : routeAware.routePageStop,
        );
      }
    }
    assert(FlTrackerHooks.route != null || FlTrackerHooks.debugNoteMissed());
    FlTrackerHooks.route?.didPush(route, previousRoute);
  }

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    super.didReplace(newRoute: newRoute, oldRoute: oldRoute);
    if (oldRoute == null) {
      FlTrackerHooks.route?.didReplace(newRoute, oldRoute);
      return;
    }
    // pushReplacement: 旧路由立即从 _listeners 中移除并收到 stop。
    // 传 `previousRoute: null` 表示「没有任何页面因此露出来」——被替换掉的是
    // 栈顶，它下面那层仍然被新路由盖着，不该收到 start / resume；新路由自己的
    // start 由它的首帧回调发出。null 也让 isPopup 参数在这里不起作用。
    _handleRouteGone(oldRoute, null, isPopup: false);
    FlTrackerHooks.route?.didReplace(newRoute, oldRoute);
  }
}
