part of 'fl_page_event.dart';

/// 一次停留为什么结束。
enum FlPageStayEndReason {
  /// 页面没了：路由被 pop / remove / replace；或容器子页所在的路由被关闭、
  /// 子页正显示着就被移出了树。
  closed,

  /// 看不见了，但不是被关掉的：被别的页面盖住、容器翻到了别的页（不保活的
  /// 子页随后被容器回收也算这一种）、外层容器或宿主路由被切走。
  /// 之后重新露出来会开始**新的一次**停留。
  hidden,

  /// App 退到了后台：用户看不见它了。移动端是切到别的 App 或回到桌面，Web 是
  /// 标签页被切走，桌面端是窗口最小化。回到前台后，仍然可见的页面会开始新的
  /// 一次停留。来电、下拉通知栏这类瞬时中断不算。
  background,
}

/// 一个页面的**一次停留**：从它露出来，到它看不见为止。
///
/// 在停留**结束时**发出，[duration] 是这一次的时长。同一个页面可以有多次停留——
/// 被别的页面盖住再露出来、切走再切回来、App 退后台再回来，各算一次，
/// [reason] 说明这一次为什么结束。
///
/// 「看得见」的口径与 `FlPageLifecycleMixin` 的 start / stop 一致：
///
/// - 上面盖的是 dialog、bottom sheet 这类弹层时页面仍然可见，停留**不中断**；
///   盖上来的是不透明的普通页面才结束；
/// - 容器子页要它所在的容器（以及所有外层容器）都停在这一页，且宿主路由可见；
/// - App 在后台的时间不计入。这一条比 `onAppBackground` 认得更宽：Web 的标签页
///   切走、桌面端的窗口最小化（生命周期停在 `hidden`、不会进 `paused`）也算。
///
/// 按页面的种类分成三种，订阅时可以只要其中一种，见 [FlTrackEvent] 的层级：
///
/// ```dart
/// // 普通页面的停留
/// FlPageTracker.instance.on<FlPageRouteStayEvent>().listen((e) {
///   analytics.track('page_stay', e.toMap());
/// });
/// // dialog / bottom sheet 的停留
/// FlPageTracker.instance.on<FlPopupRouteStayEvent>().listen(...);
/// // PageView / TabBarView / IndexedStack 子页的停留
/// FlPageTracker.instance.on<FlPageIndexStayEvent>().listen(...);
/// // 全部停留
/// FlPageTracker.instance.on<FlPageStayEvent>().listen(...);
/// ```
///
/// 同一次同步调用里先露出、又立刻看不见的页面不发事件（`popUntil` 路过的中间
/// 页、`initialRoute` 一次生成的多级栈里被盖住的那几层）。
sealed class FlPageStayEvent extends FlTrackEvent {
  const FlPageStayEvent._({
    required this.duration,
    required this.startTime,
    required this.reason,
  });

  /// 停留的是哪个页面。
  FlPageNode get page;

  /// 这一次停留了多久：结束时刻减去 [startTime]。
  ///
  /// 两个时刻都取自设备的系统时间，所以停留期间系统时间被调整（用户手动改、
  /// 网络校时）会原样反映到这里；被往回调导致算出负数时按 0 报。
  final Duration duration;

  /// 这一次停留开始的时刻（设备本地的墙上时间）。
  final DateTime startTime;

  /// 这一次停留结束的时刻：[startTime] 加 [duration]。
  DateTime get endTime => startTime.add(duration);

  /// 这一次停留为什么结束。
  final FlPageStayEndReason reason;

  /// 每种停留事件的 [toMap] 都带的三项：多久、从什么时候开始、为什么结束。
  Map<String, Object?> _timing() => <String, Object?>{
    'durationMs': duration.inMilliseconds,
    'startTimeMs': startTime.millisecondsSinceEpoch,
    'reason': reason.name,
  };
}

/// 一个路由的停留。
///
/// 按 [route] 的类别分成两种，订阅时可以只要其中一种：
///
/// - [FlPageRouteStayEvent]：普通页面；
/// - [FlPopupRouteStayEvent]：dialog、bottom sheet、其他弹出菜单，或不透明度为
///   false 的覆盖层（见 [FlRouteInfo.isPopup]）。
///
/// 两种都要就订阅本类。
sealed class FlRouteStayEvent extends FlPageStayEvent {
  /// 构造一个路由停留事件，按 [route] 的类别自动得到
  /// [FlPageRouteStayEvent] 或 [FlPopupRouteStayEvent]。
  ///
  /// 库内部按路由栈的变化自动计时并创建；包外只在通过 `FlPageTracker.emit`
  /// 上报**不走 `Navigator` 的弹层**时才需要自己计时、自己构造。
  /// [startTime] 不给时按「此刻减去 [duration]」推算。
  factory FlRouteStayEvent({
    required FlRouteInfo route,
    required Duration duration,
    DateTime? startTime,
    FlPageStayEndReason reason = FlPageStayEndReason.closed,
  }) {
    final start = startTime ?? DateTime.now().subtract(duration);
    return route.isPopup
        ? FlPopupRouteStayEvent._(
            route: route,
            duration: duration,
            startTime: start,
            reason: reason,
          )
        : FlPageRouteStayEvent._(
            route: route,
            duration: duration,
            startTime: start,
            reason: reason,
          );
  }

  const FlRouteStayEvent._({
    required this.route,
    required super.duration,
    required super.startTime,
    required super.reason,
  }) : super._();

  /// 停留的那个路由。
  final FlRouteInfo route;

  @override
  FlRouteInfo get page => route;

  /// 停留的是不是弹层，即本事件是不是 [FlPopupRouteStayEvent]。
  bool get isPopup => route.isPopup;

  @override
  Map<String, Object?> toMap() => <String, Object?>{
    'type': 'routeStay',
    'popup': isPopup,
    'page': route.toMap(),
    ..._timing(),
  };

  @override
  String toString() =>
      '${isPopup ? 'FlPopupRouteStayEvent' : 'FlPageRouteStayEvent'}'
      '(${route.name}, ${duration.inMilliseconds}ms, '
      '${reason.name})';
}

/// 普通页面的停留：[route] 不是弹层。
///
/// 被 dialog / bottom sheet 盖住期间仍在计时，被不透明的页面盖住才结束。
final class FlPageRouteStayEvent extends FlRouteStayEvent {
  const FlPageRouteStayEvent._({
    required super.route,
    required super.duration,
    required super.startTime,
    required super.reason,
  }) : super._();
}

/// 弹层的停留：[route] 是 dialog、bottom sheet、其他弹出菜单，
/// 或不透明度为 false 的覆盖层。从弹出算到关闭（或被不透明的页面盖住）。
final class FlPopupRouteStayEvent extends FlRouteStayEvent {
  const FlPopupRouteStayEvent._({
    required super.route,
    required super.duration,
    required super.startTime,
    required super.reason,
  }) : super._();
}

/// `PageView` / `TabBarView` / `IndexedStack` 中某一页的停留。
///
/// 只要用 `FlPageIndexScope` 包了就有，与子页有没有混入 `FlPageLifecycleMixin`
/// 无关。滚动型容器沿用「停稳才提交」：被 `animateToPage` 掠过去的中间页不算
/// 停留。嵌套时每一层各发各的——外层切走时，内层当前页的停留也随之结束。
final class FlPageIndexStayEvent extends FlPageStayEvent {
  /// 构造一个子页停留事件。只由 `FlPageIndexScope` 创建，不属于公开 API。
  @internal
  const FlPageIndexStayEvent({
    required this.page,
    required this.depth,
    required super.duration,
    required super.startTime,
    required super.reason,
    this.route,
  }) : super._();

  @override
  final FlIndexedPageInfo page;

  /// 这一页所在容器的嵌套深度，最外层为 0，每往里嵌一层加一。
  final int depth;

  /// 这一页的标识，等于 `page.path`，如 `/home/trade`。
  String get path => page.path;

  /// 这一页所在的路由。不在任何路由中时为 null。
  final FlRouteInfo? route;

  /// 这一页的下标。
  int get index => page.index;

  /// 这一页的名字。
  String get name => page.name;

  @override
  Map<String, Object?> toMap() => <String, Object?>{
    'type': 'pageIndexStay',
    'page': page.toMap(),
    'depth': depth,
    'path': path,
    'route': route?.toMap(),
    ..._timing(),
  };

  @override
  String toString() =>
      'FlPageIndexStayEvent($path, ${duration.inMilliseconds}ms, '
      '${reason.name})';
}
