import 'package:flutter/material.dart';

import '../lifecycle/fl_lifecycle_guard.dart';
import '../lifecycle/fl_lifecycle_manager.dart';
import '../lifecycle/fl_lifecycle_state.dart';

/// 在**非 Widget 类**（Controller / Presenter / ViewModel / Service）中接收
/// 页面生命周期的 mixin。
///
/// 与库内其他 mixin 的本质区别：**它不订阅任何事件源**，只提供
/// 「一个入口 + 一组模板回调 + 状态缓存」，事件必须由页面侧调用
/// [onLifecycleChanged] 转发进来。混入后若一个回调都不触发，先查转发链路。
///
/// ```dart
/// class DetailController with FlPageControllerMixin {
///   @override
///   void onPageResume() => _timer = Timer.periodic(_d, _poll);
///
///   @override
///   void onPagePause() => _timer?.cancel();
/// }
///
/// class _DetailPageState extends State<DetailPage> with FlPageLifecycleMixin {
///   final _controller = DetailController();
///
///   @override
///   void onLifecycleStateChanged(FlLifecycleState state) {
///     super.onLifecycleStateChanged(state); // 必须调用
///     _controller.onLifecycleChanged(state, context: context);
///   }
/// }
/// ```
///
/// 用 `FlPageLifecycleView.onStateChanged` 转发，效果等价。
///
/// 两点注意：
///
/// - 回调的触发时机、幂等性、是否重复发出**完全由转发源决定**（详见
///   [FlLifecycleState]）。绕过 `FlPageLifecycleMixin` 自行调用
///   [onLifecycleChanged]，则「start 后必跟 resume」这类保证均不成立。
/// - 不持有任何订阅，因此没有 `dispose()`；自身资源请在 [onPageDispose] 中释放。
mixin FlPageControllerMixin {
  FlLifecycleState _lifecycleState = FlLifecycleState.onPageInit;

  /// 最近一次通过 [onLifecycleChanged] 收到的事件，初值为
  /// [FlLifecycleState.onPageInit]。
  ///
  /// 记录的是「最后一个事件」而非「页面当前状态」：转场动画、App 前后台事件都会
  /// 覆盖它（push 进来的页面，最后一个事件通常是 `onPageEnterAnimationEnd`）。
  /// 判断页面状态请用 [isPageResume] / [isPagePause]。
  FlLifecycleState get lifecycleState => _lifecycleState;

  bool _resumed = false;
  bool _paused = false;

  /// 页面当前是否可交互：收到过 [FlLifecycleState.onPageResume]，且之后没有
  /// 收到 pause / stop / dispose。
  ///
  /// 只由页面可见性事件改变，转场动画与 App 前后台事件不影响它。
  bool get isPageResume => _resumed;

  /// 页面当前是否处于 pause（失去交互但还没 stop，典型是被弹窗盖住）：收到过
  /// [FlLifecycleState.onPagePause]，且之后没有收到 resume / stop / dispose。
  ///
  /// 只由页面可见性事件改变，转场动画与 App 前后台事件不影响它。
  bool get isPagePause => _paused;

  /// App 当前是否位于前台。直接转发 [FlLifecycleManager]，
  /// 与转发进来的事件无关，任何时机都可读。
  bool get isForeground => FlLifecycleManager.instance.isForeground;

  String? _routeName;
  Object? _arguments;

  /// 路由名，由页面侧调用 [setupRouteInfo] 传入，未传时为 null。
  String? get routeName => _routeName;

  /// 路由参数，由页面侧调用 [setupRouteInfo] 传入，未传时为 null。
  Object? get arguments => _arguments;

  /// 由页面侧写入路由信息，通常在 `onPageContextReady` 时调用一次。
  void setupRouteInfo(String? name, Object? arguments) {
    _routeName = name;
    _arguments = arguments;
  }

  /// 生命周期事件入口——由页面侧调用，把 [state] 分发到对应的模板回调，
  /// 并缓存到 [lifecycleState]。[context] 只透传给 [onPageContextReady]。
  ///
  /// **覆写时必须调用 `super`**（已标注 [mustCallSuper]），否则
  /// [lifecycleState] 不再更新、模板回调也不再分发。
  @mustCallSuper
  void onLifecycleChanged(FlLifecycleState state, {BuildContext? context}) {
    _lifecycleState = state;
    // 先更新状态再分发：回调里读 isPageResume / isPagePause 应当是新值。
    switch (state) {
      case FlLifecycleState.onPageResume:
        _resumed = true;
        _paused = false;
      case FlLifecycleState.onPagePause:
        _resumed = false;
        _paused = true;
      case FlLifecycleState.onPageStop || FlLifecycleState.onPageDispose:
        _resumed = false;
        _paused = false;
      // 其余事件不改变页面状态（onPageStart 之后紧跟 resume）。穷举列出而不用
      // `default`：新增枚举值时这里会编译失败，逼作者决定它算不算可见性事件。
      case FlLifecycleState.onPageInit ||
          FlLifecycleState.onPageContextReady ||
          FlLifecycleState.onPagePostFrame ||
          FlLifecycleState.onPageReassemble ||
          FlLifecycleState.onPageStart ||
          FlLifecycleState.onPageEnterAnimationStart ||
          FlLifecycleState.onPageEnterAnimationEnd ||
          FlLifecycleState.onPageLeaveAnimationStart ||
          FlLifecycleState.onPageLeaveAnimationEnd ||
          FlLifecycleState.onAppResume ||
          FlLifecycleState.onAppInactive ||
          FlLifecycleState.onAppPause ||
          FlLifecycleState.onAppForeground ||
          FlLifecycleState.onAppBackground:
        break;
    }
    // Controller 是外部代码：它的回调抛异常不该顺着转发链打回页面侧，把页面自己
    // 后续的生命周期回调一起带走（转发通常写在 `onLifecycleStateChanged` 里，
    // 那正处在页面的调用链中间）。异常照常上报，见 [FlLifecycleGuard]。
    FlLifecycleGuard.run(() => _dispatch(state, context));
  }

  void _dispatch(FlLifecycleState state, BuildContext? context) {
    final VoidCallback callback = switch (state) {
      FlLifecycleState.onPageInit => onPageInit,
      FlLifecycleState.onPageContextReady => () => onPageContextReady(context),
      FlLifecycleState.onPagePostFrame => onPagePostFrame,
      FlLifecycleState.onPageReassemble => onPageReassemble,
      FlLifecycleState.onPageStart => onPageStart,
      FlLifecycleState.onPageResume => onPageResume,
      FlLifecycleState.onPageEnterAnimationStart => onPageEnterAnimationStart,
      FlLifecycleState.onPageEnterAnimationEnd => onPageEnterAnimationEnd,
      FlLifecycleState.onPagePause => onPagePause,
      FlLifecycleState.onPageStop => onPageStop,
      FlLifecycleState.onPageLeaveAnimationStart => onPageLeaveAnimationStart,
      FlLifecycleState.onPageLeaveAnimationEnd => onPageLeaveAnimationEnd,
      FlLifecycleState.onPageDispose => onPageDispose,
      FlLifecycleState.onAppResume => onAppResume,
      FlLifecycleState.onAppInactive => onAppInactive,
      FlLifecycleState.onAppPause => onAppPause,
      FlLifecycleState.onAppForeground => onAppForeground,
      FlLifecycleState.onAppBackground => onAppBackground,
    };
    callback();
  }

  // ── 页面生命周期回调模板（子类覆写） ───────────────────────────────

  /// 页面初始化（`State.initState`）。此时拿不到 `ModalRoute`，
  /// `context` 也不能访问 `InheritedWidget`。
  @protected
  void onPageInit() {}

  /// 依赖就绪，可安全使用 [context]（页面首次 `didChangeDependencies`
  /// 且成功拿到 `ModalRoute`）。这是唯一带参数的回调。
  ///
  /// **可能永不触发**：页面不处于任何路由中时（`ModalRoute.of` 为 null），
  /// 本回调与转场动画回调都不会触发。首帧的 start / resume 与移出树时的
  /// pause / stop 不受影响，照常发出。
  @protected
  void onPageContextReady(BuildContext? context) {}

  /// 首帧渲染完成，可安全读取 `RenderObject` 与尺寸。
  ///
  /// 由 `FlPageLifecycleMixin` 转发时**一定早于** [onPageStart] / [onPageResume]，
  /// PageView 子页也是如此（它的 start 走帧末队列，同样排在本回调之后）。
  /// 因此可以在这里量好尺寸，[onPageStart] 里直接用。
  @protected
  void onPagePostFrame() {}

  /// 热重载，**仅 Debug 模式**。
  @protected
  void onPageReassemble() {}

  /// 页面变为可见。转发源保证发出后紧跟一次 [onPageResume]。
  @protected
  void onPageStart() {}

  /// 页面变为可交互。适合：恢复动画、刷新数据、埋点曝光。
  @protected
  void onPageResume() {}

  /// 入场转场动画开始（`AnimationStatus.forward`）。
  ///
  /// **首次 push 入场时不保证触发**（dialog、bottom sheet、没有 `HeroController`
  /// 的嵌套 Navigator 里收不到），不要依赖它做首屏逻辑；需要「页面开始进场」请用
  /// [onPageContextReady]。与可见性状态机无关，没有幂等保证。
  ///
  /// iOS 侧滑返回**开始拖动**时也会收到本回调（不是 leaveStart）：此刻的意思是
  /// 「用户开始往外拖」，不是页面在入场。
  ///
  /// 触发条件与时序详见 `FlLifecycleState.onPageEnterAnimationStart`。
  @protected
  void onPageEnterAnimationStart() {}

  /// 入场转场动画结束（`AnimationStatus.completed`），适合把重量级操作推迟到这里。
  ///
  /// **可能触发两次**（iOS 侧滑返回拖到一半放弃），放在这里的请求、埋点须自行幂等。
  ///
  /// 详见 `FlLifecycleState.onPageEnterAnimationEnd`。
  @protected
  void onPageEnterAnimationEnd() {}

  /// 页面失去交互焦点，**可能仍然可见**（如被弹窗遮挡）。
  @protected
  void onPagePause() {}

  /// 页面完全不可见。转发源保证发出前已补发 [onPagePause]。
  @protected
  void onPageStop() {}

  /// 退场转场动画开始（`AnimationStatus.reverse`）。
  ///
  /// iOS 侧滑返回在松手、确定返回时才发出（开始拖动时收到的是 enterStart），不可逆操作仍建议放在
  /// [onPageLeaveAnimationEnd] 或 [onPageDispose]。与 [onPageStop] 相互独立，先后顺序
  /// 不作保证。
  ///
  /// 详见 `FlLifecycleState.onPageLeaveAnimationStart`。
  @protected
  void onPageLeaveAnimationStart() {}

  /// 退场转场动画结束（`AnimationStatus.dismissed`），页面确实退出了，适合放
  /// 不可逆操作。
  ///
  /// 详见 `FlLifecycleState.onPageLeaveAnimationEnd`。
  @protected
  void onPageLeaveAnimationEnd() {}

  /// 页面销毁（`State.dispose`），能收到的**最后一个页面事件**。
  ///
  /// 本 mixin 没有自动释放机制，自身的 Stream / Timer / 订阅请在这里释放。
  @protected
  void onPageDispose() {}

  // ── App 生命周期回调模板（子类覆写） ───────────────────────────────

  /// App 进入 `AppLifecycleState.resumed`——**原始状态，不做过滤**：下拉通知栏后
  /// 收起、来电挂断这类没有真正离开 App 的中断也会触发。只要「真的从后台回来」
  /// 请用 [onAppForeground]。
  ///
  /// 详见 `FlLifecycleState.onAppResume`。
  @protected
  void onAppResume() {}

  /// App 进入 `AppLifecycleState.inactive`（可见但不可响应输入的临时中断），
  /// 收到时还判断不了接下来是回前台还是进后台。
  ///
  /// 详见 `FlLifecycleState.onAppInactive`。
  @protected
  void onAppInactive() {}

  /// App 进入 `AppLifecycleState.paused`（已不可见）。
  ///
  /// 详见 `FlLifecycleState.onAppPause`。
  @protected
  void onAppPause() {}

  /// App 切换到前台（由 [FlLifecycleManager] 判定，过滤了 transient 中断）
  @protected
  void onAppForeground() {}

  /// App 切换到后台（由 [FlLifecycleManager] 判定）
  @protected
  void onAppBackground() {}

  /// 所在 `PageView` 的页码变化，参数为 (旧页码, 新页码)。
  ///
  /// **不经 [onLifecycleChanged] 分发**——页码变化不属于 [FlLifecycleState]，
  /// 需由页面侧在 `onPageIndexChanged` 中直接调用本方法转发。
  void onPageIndexChanged(int from, int to) {}
}
