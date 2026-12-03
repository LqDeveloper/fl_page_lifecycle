import 'package:flutter/widgets.dart';
import 'package:meta/meta.dart';

import '../lifecycle/fl_lifecycle_guard.dart';
import 'fl_change_outlet.dart';
import 'fl_navigation_source.dart';
import 'fl_navigator_scope.dart';
import 'fl_page_event.dart';
import 'fl_page_stay_tracker.dart';
import 'fl_tracker_hooks.dart';

/// 路由栈变化时**所有** tracker 相关的工作：路由切换事件、停留计时、记录嵌套
/// `Navigator` 外层的子页。
///
/// 经 [FlRouteHook] 接到 `FlRouteObserver` 上：观察者的本职是页面生命周期
/// 分发，它不 import 本文件，只在每个回调的生命周期分发**之后**调一次钩子。
/// 改 tracker 不会碰到生命周期的分发顺序。
///
/// 每个方法内部按「记录 Navigator → 发切换事件 → 停留计时」的顺序执行，三件事
/// 各自整段隔离异常：附加功能出任何问题都不该漏进 `Navigator` 的通知流程。
@internal
final class FlRouteTracking implements FlRouteHook {
  /// 由 `FlPageTracker` 构造时创建并挂到 `FlTrackerHooks.route` 上。
  FlRouteTracking(this._outlet);

  /// 切换事件发到哪，见 [FlChangeOutlet]。
  final FlChangeOutlet _outlet;

  static FlPageStayTracker get _stays => FlPageStayTracker.instance;

  /// [route] 进了栈，[previousRoute] 是它正下方那个（被盖住的）。
  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    _noteNavigator(route);
    _emit(FlRouteAction.push, route, previousRoute);
    _stays.routePushed(route, previousRoute);
  }

  /// [route] 被 pop；[revealed] 表示 [previousRoute] 是不是真的因此露了出来。
  @override
  void didPop(
    Route<dynamic> route,
    Route<dynamic>? previousRoute, {
    required bool revealed,
  }) {
    _noteNavigator(route);
    _emit(
      FlRouteAction.pop,
      route,
      previousRoute,
      previousRevealed: revealed,
      leaving: route,
    );
    _stays.routeGone(route);
  }

  /// [route] 被 remove；[revealed] 同 [didPop]。
  @override
  void didRemove(
    Route<dynamic> route,
    Route<dynamic>? previousRoute, {
    required bool revealed,
  }) {
    _noteNavigator(route);
    _emit(
      FlRouteAction.remove,
      route,
      previousRoute,
      previousRevealed: revealed,
      leaving: route,
    );
    _stays.routeGone(route);
  }

  /// [oldRoute] 被换成 [newRoute]。
  @override
  void didReplace(Route<dynamic>? newRoute, Route<dynamic>? oldRoute) {
    _noteNavigator(newRoute ?? oldRoute);
    _emitReplace(newRoute, oldRoute);
    _stays.routeReplaced(newRoute, oldRoute);
  }

  /// 把 [route] 所在 `Navigator` 外面那层子页的 path 记下来，供路由的 `path`
  /// 使用（tab 内独立路由栈：`/home/feed/detail`）。
  ///
  /// 放在观察者回调里做，是因为此刻 `Navigator` 一定处于活跃状态；停留事件可能
  /// 在整棵树拆除途中才构造，那时再往上查祖先会触发框架断言。
  static void _noteNavigator(Route<dynamic>? route) {
    final navigator = route?.navigator;
    if (navigator == null) {
      return;
    }
    FlLifecycleGuard.run(
      () => FlNavigatorScopes.instance.resolve(navigator),
      context: '记录嵌套 Navigator 外层的子页名字时',
    );
  }

  /// replace 的上报。`Navigator.replace` / `replaceRouteBelow` 换的是栈中间的
  /// 路由时，新路由并没有露出来，[FlRouteChangeEvent.to] 不该是它——判据是
  /// `Route.isCurrent`，与观察者判断「是否露出来」相同。
  void _emitReplace(Route<dynamic>? newRoute, Route<dynamic>? oldRoute) {
    if (newRoute == null) {
      return;
    }
    _emit(
      FlRouteAction.replace,
      newRoute,
      oldRoute,
      routeOnTop: newRoute.isCurrent,
      leaving: oldRoute,
    );
  }

  /// 把一次路由变化发到 `FlPageTracker` 这个统一出口上。
  ///
  /// 事件的构造整段包在 guard 里：`routeNameResolver` / `routeKindResolver` 是
  /// 外部代码，抛出的异常不能漏进 `Navigator` 的通知流程。没有订阅者（或切换
  /// 事件关着）时不构造任何事件对象，但「离开时在哪个子页」照常记下：关着时
  /// 被盖住的路由，重新打开后返回时要用得上。
  ///
  /// [leaving] 是这次离开的那个路由（pop / remove 的主角、replace 被换掉的那个），
  /// 事件的 `result` 取它的返回值。路由的描述在这里**当场**算好，等返回值的
  /// 只是把它填进去，resolver 不会被推迟到别的时机调用。
  void _emit(
    FlRouteAction action,
    Route<dynamic> route,
    Route<dynamic>? previousRoute, {
    bool previousRevealed = false,
    bool routeOnTop = true,
    Route<dynamic>? leaving,
  }) {
    // 路由切换事件的两端都补上子页，补哪个全由 [FlNavigationSource] 决定：
    // 离开的一端补「这次导航从哪个子页里发起」，pop / remove 后露出来的那一端
    // 用它上次离开时记下的，返回时的 to 与离开时的 from 一致。
    // 这两步只是 Expando 读写、不调外部代码，放在「有没有人在听」之前。
    final source = FlNavigationSource.instance;
    final returning =
        action == FlRouteAction.pop || action == FlRouteAction.remove;
    final page = source.leaving(route);
    final previousPage = previousRoute == null
        ? null
        : returning
        ? source.returning(previousRoute)
        : source.leaving(previousRoute);
    final outlet = _outlet;
    if (!outlet.wantsChangeEvents()) {
      return;
    }
    FlLifecycleGuard.run(() {
      final routeInfo = outlet.describeRoute(route, page: page);
      final previousInfo = previousRoute == null
          ? null
          : outlet.describeRoute(previousRoute, page: previousPage);
      FlRouteChangeEvent build(Object? result) => FlRouteChangeEvent(
        action: action,
        route: routeInfo,
        previousRoute: previousInfo,
        previousRevealed: previousRevealed,
        routeOnTop: routeOnTop,
        result: result,
      );
      if (leaving == null) {
        outlet.emit(build(null));
      } else {
        outlet.emitWithResult(leaving, build);
      }
    }, context: '构造路由切换事件时（routeNameResolver / routeKindResolver）');
  }
}
