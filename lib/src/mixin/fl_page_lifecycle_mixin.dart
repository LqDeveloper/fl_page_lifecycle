import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../delegate/fl_app_lifecycle_delegate.dart';
import '../delegate/fl_page_index_delegate.dart';
import '../delegate/fl_page_route_delegate.dart';
import '../delegate/fl_page_visibility_state.dart';
import '../lifecycle/fl_lifecycle_guard.dart';
import '../lifecycle/fl_lifecycle_state.dart';
import '../lifecycle/fl_path.dart';
import '../lifecycle/lifecycle_route_aware.dart';
import '../tracker/fl_tracker_hooks.dart';

/// 给 `State` 装上完整的页面生命周期：start / resume / pause / stop，
/// 加上首帧、转场动画、App 前后台与 `PageView` 切页。
///
/// 这是本库的主入口。混入即可用，**不需要**手动调任何初始化或释放方法：
///
/// ```dart
/// class _DetailPageState extends State<DetailPage> with FlPageLifecycleMixin {
///   @override
///   void onPageResume() => _startVideo();      // 页面可交互了
///
///   @override
///   void onPagePause() => _pauseVideo();       // 被弹窗盖住 / 即将离开
///
///   @override
///   Widget build(BuildContext context) => ...;
/// }
/// ```
///
/// 前提是 [FlRouteObserver] 已注册到 `Navigator` 上，否则路由驱动的四个事件
/// 收不到（debug 下会提示一次）。
///
/// ## 语义保证
///
/// - **成对**：start 之后必有 stop，pause 之后必有 resume 或 stop；
///   `dispose` 时会补发缺的那半边。
/// - **幂等**：重复触发被内部标志位挡掉，不会连发两次 start。
/// - **顺序**：`onPagePostFrame` 一定早于首帧的 start，因此可以在 postFrame
///   里量好尺寸、start 里直接用。
/// - **弹窗只 pause 不 stop**：被 `PopupRoute` 或非不透明路由
///   （`opaque: false`）盖住时页面仍然可见，
///   判断可见性用 [isPageAppeared]，不要用 [isCurrent]。
///
/// 每个事件的确切触发时机、不会触发的情形与典型时序，都写在
/// [FlLifecycleState] 的文档里——**那里是本库的生命周期契约**，
/// 下面的回调只做一行摘要并指回去。
///
/// ## 两个默认关闭的开关
///
/// [observePageIndex] 与 [observeAppLifecycle] 默认都是 false。位于 `PageView` /
/// `TabBarView` 中要按页码驱动可见性时开前者；需要 App 前后台事件时开后者，
/// 后者默认关掉是为了摊薄实例成本（打开后每个实例多两条全局流订阅）。
/// 页码、页名这些只读信息不受前者影响，不开也能读到。
///
/// ## 相关类型
///
/// - 不想混入 `State`？用 `FlPageLifecycleView` 包一层，事件走回调抛出。
/// - 想在 Controller / ViewModel 里收事件？用 `FlPageControllerMixin`。
/// - 只要路由事件或只要动画事件？用 `FlPageRouteMixin` /
///   `FlAnimationLifecycleMixin`，**不要**与本 mixin 叠加使用。
mixin FlPageLifecycleMixin<T extends StatefulWidget> on State<T>
    implements LifecycleRouteAware {
  /// 路由相关处理（取路由、订阅路由事件、监听转场动画）全部委托给它。
  late final FlPageRouteDelegate _routeDelegate = FlPageRouteDelegate(
    host: this,
    onEnterAnimationStart: _handleEnterAnimationStart,
    onEnterAnimationEnd: _handleEnterAnimationEnd,
    onLeaveAnimationStart: _handleLeaveAnimationStart,
    onLeaveAnimationEnd: _handleLeaveAnimationEnd,
  );

  /// App 生命周期相关处理（前后台切换、AppLifecycleState）全部委托给它。
  late final FlAppLifecycleDelegate _appDelegate = FlAppLifecycleDelegate(
    onForeground: _handleAppForeground,
    onBackground: _handleAppBackground,
    onStateChanged: appLifecycleChanged,
  );

  /// 页码相关处理（判断是否位于按页码驱动的容器中、监听页码变化）全部委托给它。
  late final FlPageIndexDelegate _pageIndexDelegate = FlPageIndexDelegate(
    onPageShow: _notifyPageIndexShow,
    onPageHide: _notifyPageStop,
    onIndexChanged: onPageIndexChanged,
  );

  /// 本页所在路由的名字（`RouteSettings.name`）。
  ///
  /// [onPageContextReady] 之前、以及页面不处于任何路由中时为 null。
  String? get routeName => _routeDelegate.routeName;

  /// 本页所在路由的参数（`RouteSettings.arguments`，即 `Navigator.pushNamed`
  /// 的 `arguments`）。
  ///
  /// [onPageContextReady] 之前、以及页面不处于任何路由中时为 null。
  Object? get arguments => _routeDelegate.arguments;

  /// 本页是否位于按页码驱动的容器（`PageView` / `TabBarView` / `IndexedStack`）中，
  /// 即是否命中了 `FlPageIndexScope`。与 [observePageIndex] 无关。
  /// 首次 `didChangeDependencies` 之前恒为 false。
  bool get isInPageScope => _pageIndexDelegate.isInPageScope;

  /// 本页在所属容器中的页码，由 `FlPageIndexScope` 自动下发，**只读**。
  ///
  /// 不在任何 Scope 中（或首次 `didChangeDependencies` 之前）为 -1。
  int get pageIndex => _pageIndexDelegate.pageIndex;

  /// 本页的名字，**只读**。普通路由页与容器子页用同一个 getter：
  ///
  /// - 容器子页（`PageView` / `TabBarView` / `IndexedStack` 里包了 `FlPageIndexScope`）：
  ///   该页的名字——`wrapChildren(names:)` / `wrapItemBuilder(nameBuilder:)` 给的，
  ///   没给时是 `容器类型_页码`（如 `TabBarView_1`）；
  /// - 普通路由页：路由名（`RouteSettings.name`，没有时取
  ///   `FlPageTracker.routeNameResolver` 的结果）。
  ///
  /// 与 [observePageIndex] 无关，不开也能读到。都拿不到（无名路由、或首次
  /// `didChangeDependencies` 之前）时为 null。
  ///
  /// 子页内部更深处的 Widget 混入本 mixin 时，读到的是**所在那一页**的名字。
  /// tab 内独立路由栈里的页面读到的是它自己的路由名，而不是外层 tab 的名字。
  String? get pageName {
    if (_ownsScopePage) {
      return _pageIndexDelegate.pageName;
    }
    return _resolvedRouteName;
  }

  /// 本页的标识，**只读**：所在页面的路由 path 拼上子页的 path。
  ///
  /// - 普通路由页：`/home`；
  /// - 容器子页：`/home/trade`，嵌套时 `/home/trade/spot`；
  /// - tab 内独立路由栈里的页面：`/home/feed/detail`。
  ///
  /// 与 `FlPageTracker` 事件里的 `path` 是同一个值，统一上报用它；[pageName]
  /// 只是名字 / 别名。子页自己的那一段取 `wrapChildren(paths:)` /
  /// `wrapItemBuilder(pathBuilder:)` 给的 path，没给时用它的名字。拼接时中间恰好
  /// 一个 `/`（根路由 `/` 拼 `/trade` 得到 `/trade`）。路由页没有名字时为 null
  /// （嵌套栈里的也一样，不借用外层 tab 的 path）。与 [observePageIndex] 无关。
  String? get pagePath {
    if (_ownsScopePage) {
      return _pageIndexDelegate.path;
    }
    // 路由页：与事件里的 path 同一条规则——路由段去掉 query / fragment；没有
    // 名字时为 null，嵌套栈里的也不借用外层 tab 的 path。
    final routePath = FlPath.ofRoute(_resolvedRouteName);
    if (routePath == null) {
      return null;
    }
    return _pageIndexDelegate.isInPageScope
        ? FlPath.join(_pageIndexDelegate.path, routePath)
        : routePath;
  }

  /// 本宿主是不是就在最近一层 Scope 的那一页上（同一个路由里）。
  ///
  /// 为 false 的典型情况是 tab 内独立路由栈：外层 tab 包了 Scope，栈里被 push
  /// 的页面在另一个路由中，它的名字应该是自己的路由名。
  bool get _ownsScopePage =>
      _pageIndexDelegate.isInPageScope &&
      identical(_pageIndexDelegate.scopeRoute, _routeDelegate.modalRoute);

  /// 与 `FlPageTracker` 事件里的路由名同一个口径，挂上路由时取一次。
  String? _resolvedRouteName;

  /// 本页所在层当前展示的页码，未能确定时为 -1。
  int get currentPageIndex => _pageIndexDelegate.currentIndex;

  /// `FlPageIndexScope` 的嵌套深度，取值与 `ScrollNotification.depth` 对齐：
  /// 最外层为 0，每往里嵌一层（如 `PageView` 里再套 `TabBarView`）加一；
  /// 不在任何 Scope 中为 -1。
  int get pageScopeDepth => _pageIndexDelegate.depth;

  /// 是否按页码驱动可见性，**默认 false**：不做判定，
  /// 页面首帧后直接按普通页面发出 start / resume。
  ///
  /// 页面位于 `PageView` / `TabBarView` / `IndexedStack` 中（外面包了
  /// `FlPageIndexScope`）、需要由页码而非路由驱动 start / stop 时，覆写它返回 true。
  ///
  /// 嵌套时**每一层容器都要包 `FlPageIndexScope`**：只包外层、漏掉内层不会报错，
  /// 本页会静默绑到外层的 Scope 上，切内层子页收不到 start / stop。打开本开关后
  /// debug 下会检查离本页最近的那个容器有没有包上，没包就提示一次。
  ///
  /// **必须在整个生命周期内保持不变**，debug 下有断言把关。可见性状态机是
  /// 有状态的：中途翻转会留下对不齐的中间态——由 false 变 true 时，本页可能
  /// 已经在首帧发过 start，此刻却不是当前页，于是停在「屏幕外却是 started」；
  /// 由 true 变 false 时则可能停在「本该可见却是 stopped」。要动态控制可见性，
  /// 请改用 `FlPageIndexScope` 的挂载与否，而不是翻这个开关。
  ///
  /// 关掉时页码、页名照样能读（[isInPageScope] / [pageIndex] / [pageName]），
  /// 但 [onPageIndexChanged] 不会发出。
  bool get observePageIndex => false;

  /// 是否订阅 App 前后台事件，**默认 false**：[onAppForeground] /
  /// [onAppBackground] / [appLifecycleChanged] 与对应的三个 App 枚举事件
  /// 都不发出，页面生命周期本身不受影响。需要这些事件时覆写它返回 true。
  ///
  /// 默认关掉是为了**摊薄实例成本**：打开后每个混入本 mixin 的 `State` 都会
  /// 订阅两条全局广播流，一次 App 前后台切换要在同一帧内同步 fan-out 给所有
  /// 存活实例。单个路由页可以忽略，但把 `FlPageLifecycleView` 用在列表项上时
  /// （几百个实例）就很可观——只在真正需要 App 事件的页面上打开。
  ///
  /// **必须在整个生命周期内保持不变**：只在 `initState` 中读取一次，
  /// 运行时改变无效，debug 下有断言把关。
  bool get observeAppLifecycle => false;

  /// App 当前是否位于前台。不依赖任何生命周期时机，随时可读，
  /// 也不依赖 [observeAppLifecycle]（它同步读 `WidgetsBinding.lifecycleState`）。
  bool get isForeground => _appDelegate.isForeground;

  /// 本页当前是否可见，即已发出 [onPageStart] 且尚未发出 [onPageStop]。
  ///
  /// 用于在异步回调返回时判断「页面还在不在前台」，避免对已 stop 的页面做
  /// 刷新、埋点这类动作。
  bool get isPageAppeared => _visibility.isAppeared;

  /// 本页当前是否可交互，即已发出 [onPageResume] 且尚未发出 [onPagePause]。
  bool get isPageResumed => _visibility.isResumed;

  /// 本页是不是**所在 Navigator** 的栈顶路由。实时查询，不缓存。
  ///
  /// 三个容易踩的点：
  ///
  /// - 被弹窗（`PopupRoute`）盖住时为 false，但此刻页面**仍然可见**——弹窗只
  ///   触发 [onPagePause] 不触发 [onPageStop]，判断可见性请用 [isPageAppeared]；
  /// - 嵌套 Navigator 时只反映**本层**：内层栈顶页即使整个内层 Navigator 被
  ///   外层路由盖住，这里依然是 true；
  /// - 转场动画期间就已经翻转：被 pop 的路由在动画**开始**时就不再是栈顶，
  ///   要判断转场真的结束请用 [onPageEnterAnimationEnd] /
  ///   [onPageLeaveAnimationEnd]。
  ///
  /// 不在任何路由中（`ModalRoute.of` 为 null）时为 false，因此**不要**拿它去
  /// 过滤生命周期事件——那会把非路由页面永久挡死。
  bool get isCurrent => _routeDelegate.isCurrent;

  /// start / resume / pause / stop 的配对与幂等，以及离开树时的那几步
  /// （摘下期间不发 start、摘下时补发 stop），规则见 [FlPageVisibilityState]。
  late final FlPageVisibilityState _visibility = FlPageVisibilityState(
    onStart: () => _emit(onPageStart, FlLifecycleState.onPageStart),
    onResume: () => _emit(onPageResume, FlLifecycleState.onPageResume),
    onPause: () => _emit(onPagePause, FlLifecycleState.onPagePause),
    onStop: () => _emit(onPageStop, FlLifecycleState.onPageStop),
    // 没有 `ModalRoute` 的页面 `isCurrent` 恒为 false，所以先判 `isAttached`。
    isCovered: () => _routeDelegate.isAttached && !_routeDelegate.isCurrent,
    // 保证 onPagePostFrame 一定早于 start：此时布局与绘制已完成，宿主在
    // onPageStart 里可以直接用上量到的尺寸。
    beforeStart: _notifyPostFrame,
  );

  bool _hasPostFrame = false;

  /// 是否真的调用过 `_appDelegate.attach()`。
  ///
  /// `dispose` 以它为准而**不是**重读 [observeAppLifecycle]：那两个开关本该恒定
  /// （[_debugCheckSwitchesStable] 会在 debug 下拦住翻转），但断言在 release 下
  /// 不执行，开关一旦被改成 false，重读就会跳过 detach，让委托持有的两条全局流
  /// 订阅永不释放。记录「实际做过什么」而不是「现在该做什么」，这条路径就不存在。
  bool _didAttachApp = false;

  /// 两个开关的首次取值，仅用于 debug 断言，见 [_debugCheckSwitchesStable]。
  bool? _debugObservePageIndex;
  bool? _debugObserveAppLifecycle;

  /// 两个开关都必须在整个生命周期内保持不变，翻转会让可见性状态机对不齐。
  bool _debugCheckSwitchesStable() {
    assert(() {
      _debugObservePageIndex ??= observePageIndex;
      _debugObserveAppLifecycle ??= observeAppLifecycle;
      assert(
        observePageIndex == _debugObservePageIndex,
        'observePageIndex 在运行时被改成了 $observePageIndex（初始为 '
        '$_debugObservePageIndex）。它必须在整个生命周期内保持不变，'
        '否则可见性状态机会停在对不齐的中间态。',
      );
      assert(
        observeAppLifecycle == _debugObserveAppLifecycle,
        'observeAppLifecycle 在运行时被改成了 $observeAppLifecycle（初始为 '
        '$_debugObserveAppLifecycle）。它只在 initState 读取一次，改了也不会生效。',
      );
      return true;
    }());
    return true;
  }

  @override
  void initState() {
    super.initState();
    assert(_debugCheckSwitchesStable());
    if (observeAppLifecycle) {
      _didAttachApp = true;
      _appDelegate.attach();
    }

    _emit(onPageInit, FlLifecycleState.onPageInit);
    WidgetsBinding.instance.addPostFrameCallback((timeStamp) {
      if (_visibility.isDisposed) {
        return;
      }
      _notifyPostFrame();
      _startIfNotInPageScope();
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // 判断本页是不是 PageView 的一页：`FlPageIndexScope` 是 InheritedWidget，
    // 这里才是注册依赖的合法时机，Scope 变化（页码调整、控制器被换掉）也能
    // 通过重新进入本方法被感知到。这里只做绑定，不发出任何事件。
    assert(_debugCheckSwitchesStable());
    // 总是读一次 Scope：页名、页码这些只读信息不该依赖开关。开关只决定要不要
    // 订阅可见性推送、按页码发 start / stop。
    _pageIndexDelegate.attach(context, observe: observePageIndex);

    // 「首次成功才发事件、失败留到下次重试」的语义由委托持有，
    // 见 [FlPageRouteDelegate.attachOnce]。
    if (!_routeDelegate.attachOnce(context)) {
      return;
    }
    final route = _routeDelegate.modalRoute;
    if (route != null) {
      // routeNameResolver 是外部代码，抛异常时按没有名字处理（异常照常上报）。
      FlLifecycleGuard.run(() {
        _resolvedRouteName = FlTrackerHooks.routeNameOf(route);
      }, context: '解析路由名字时（routeNameResolver）');
    }
    _emit(
      () => onPageContextReady(
        _routeDelegate.routeName,
        _routeDelegate.arguments,
      ),
      FlLifecycleState.onPageContextReady,
    );
  }

  @override
  void reassemble() {
    super.reassemble();
    if (kDebugMode) {
      _emit(onPageReassemble, FlLifecycleState.onPageReassemble);
    }
  }

  /// 在「被移出树时补发的回调」里调用时，只执行 [fn]、不标脏；其余时候与
  /// `State.setState` 完全相同。
  ///
  /// Widget 从树上摘下的那一刻，Flutter 不存在一个可以合法 `setState` 的时机：
  /// `deactivate` 里它断言「called during build」（Element 的父指针已被清空），
  /// `dispose` 里断言 Element 已 defunct，而 `mounted` 在这两处都还是 true，
  /// `if (mounted) setState(...)` 拦不住。可宿主并不知道自己的 `onPagePause` / `onPageStop`
  /// 这一次是在摘下时被调用的——同一个回调在被路由盖住时调用，`setState` 完全合法。
  ///
  /// 所以由本 mixin 兜住：这段时间里的 `setState` 照常执行赋值，只是不再请求重建
  /// （一个正在离开树的 Widget 本来也不会再 build）。回调里 `setState` 之后的
  /// 语句因此能照常执行。
  ///
  /// 范围只限于本 mixin **同步分发回调的那一小段**，不是整个销毁之后：异步回来
  /// 再 `setState` 仍会得到 Flutter 原本的「called after dispose」报错，那是真实
  /// 的泄漏信号，不该被吞掉。
  @override
  void setState(VoidCallback fn) {
    if (_visibility.isDispatchingDetached) {
      fn();
      return;
    }
    super.setState(fn);
  }

  /// 从树上摘下：在这里补发与 start 配对的 pause / stop。
  ///
  /// 为什么是这里而不是 `dispose`：`dispose` 时 Element 已经 deactivate 过，宿主在
  /// `onPagePause` / `onPageStop` 里用 `context` 查 `InheritedWidget`
  /// （`Theme.of` / `Provider.of`）会失败——debug 下是断言，release 下查不到祖先。
  /// 而 `PageView` / `TabBarView` 不保活的子页每次被翻走走的都是这条补发路径。
  /// `deactivate` 时依赖表还在，查找合法（框架文档明确 `deactivate` 里可以查）。
  ///
  /// `setState` 在这里同样不被框架允许，由 [setState] 的覆写兜住。
  ///
  /// 直接 stop 而不过「是不是当前页」的判断，理由同 [dispose] 里那段注释：
  /// 被滑走的子页此刻 isCurrentPage 已是 false，过判断会漏掉配对的 stop。
  ///
  /// 代价：带 `GlobalKey` 的 Widget 换父节点时也会经过这里，随后由 [activate]
  /// 重新 start，于是它会多收到一对 stop / start。
  @override
  void deactivate() {
    try {
      _visibility.deactivate();
    } finally {
      super.deactivate();
    }
  }

  /// 被 `GlobalKey` 重新挂回树上：按当前可见性补一次 start。
  ///
  /// 放到帧末再判定，与首帧的 start 是同一套时机——此刻还在构建期，新位置的
  /// 路由与页码依赖要等 `didChangeDependencies` 才更新。
  @override
  void activate() {
    super.activate();
    _visibility.activate();
    WidgetsBinding.instance.addPostFrameCallback((timeStamp) {
      if (_visibility.isDetached) {
        return;
      }
      if (!_isCurrentPage || _visibility.isCovered) {
        return;
      }
      _notifyPageStart();
    });
  }

  @override
  void dispose() {
    _visibility.markDisposed();
    // 兜底补发与 onPageDispose 都在 Element 已 defunct 时分发，见 [setState]。
    //
    // 下面每一层 try/finally 的作用都一样：**宿主回调是外部代码，随时可能抛**，
    // 而资源释放与 `super.dispose()` 一次都不能少。回调与释放的先后顺序保持不变，
    // 因此 onPageStop 里 routeName 仍可读、onPageDispose 里仍为 null；
    // finally 也不吞异常，宿主的错误照常上抛。
    //
    // App 委托在开关关掉时从未被创建过，这里不去碰它——`late final` 一读就会
    // 实例化，只为了调一次空操作的 detach 不值得（列表里放几百个
    // FlPageLifecycleView 时尤其）。用 _didAttachApp 而不是重读开关，理由见字段文档。
    // 页码委托每次都会在 didChangeDependencies 里 attach，detach 可重复调用，
    // 直接调即可。
    try {
      _visibility.runDetached(() {
        try {
          if (_didAttachApp) {
            _appDelegate.detach();
          }
          // 正常情况下 pause / stop 已经在 [deactivate] 里补发过，这里是幂等的兜底。
          // 直接 stop、不过「是不是 PageView 当前页」的判断：页面已经在销毁，
          // 被滑走的子页在这一刻 isCurrentPage 已经是 false，过判断会让它带着
          // appeared 状态直接销毁，收不到与 onPageStart 配对的 onPageStop。
          _notifyPageStop();
        } finally {
          _routeDelegate.detach();
          _pageIndexDelegate.detach();
          _emit(onPageDispose, FlLifecycleState.onPageDispose);
        }
      });
    } finally {
      super.dispose();
    }
  }

  /// App 切换到前台，由 [_appDelegate] 回调。
  void _handleAppForeground() {
    _emit(onAppForeground, FlLifecycleState.onAppForeground);
  }

  /// App 切换到后台，由 [_appDelegate] 回调。
  void _handleAppBackground() {
    _emit(onAppBackground, FlLifecycleState.onAppBackground);
  }

  /// 入场转场动画播放开始，由 [_routeDelegate] 回调。
  void _handleEnterAnimationStart() {
    _emit(
      onPageEnterAnimationStart,
      FlLifecycleState.onPageEnterAnimationStart,
    );
  }

  /// 入场转场动画播放完毕，由 [_routeDelegate] 回调。
  void _handleEnterAnimationEnd() {
    _emit(onPageEnterAnimationEnd, FlLifecycleState.onPageEnterAnimationEnd);
  }

  /// 退场转场动画播放开始，由 [_routeDelegate] 回调。
  void _handleLeaveAnimationStart() {
    _emit(
      onPageLeaveAnimationStart,
      FlLifecycleState.onPageLeaveAnimationStart,
    );
  }

  /// 退场转场动画播放完毕，由 [_routeDelegate] 回调。
  void _handleLeaveAnimationEnd() {
    _emit(onPageLeaveAnimationEnd, FlLifecycleState.onPageLeaveAnimationEnd);
  }

  /// 首帧渲染完成后，为**不在 PageView 中**的页面发出 start。
  ///
  /// 位于 PageView 中的页面不走这里——start 要等页码切到本页，由
  /// [_pageIndexDelegate] 回调 [_notifyPageStart]（首页在 `attach` 当场即可
  /// 确定，同样无需等待用户滑动）。
  ///
  /// 之所以留在首帧回调而不是跟着 `attach` 一起放进 `didChangeDependencies`：
  /// 这里是**同步**发出 start / resume 的，放进构建期会让宿主在回调里
  /// `setState` 直接报错。
  ///
  /// 已挂到路由上时还要过一道栈顶判断：页面向 [FlRouteObserver] 订阅是在
  /// `didChangeDependencies` 里，晚于 `Navigator` 同步发出的 `didPush`，因此
  /// 「本页被 push、同一帧内又被别的路由盖住」时收不到那次 stop（`initialRoute`
  /// 生成多级栈、连续两次 push 都会这样）。不加判断就会给一个从未露面的页面
  /// 发出 start，且没有配对的 stop 来纠正——之后上层被 pop 时发来的 start 会
  /// 被 `isAppeared` 挡掉。
  void _startIfNotInPageScope() {
    if (observePageIndex && _pageIndexDelegate.isInPageScope) {
      return;
    }
    // 只在确实挂到了路由上时才做这个判断：没有 `ModalRoute` 的页面
    // （作为普通子 Widget 嵌入）`isCurrent` 恒为 false，用它挡会永久挡死。
    // 被弹窗盖住而在这里被挡掉的页面，由 [_checkNotifyPageResume] 补发。
    if (_visibility.isCovered) {
      return;
    }
    _notifyPageStart();
  }

  /// PageView 切到本页时的 show，由 [_pageIndexDelegate] 回调。
  ///
  /// 与首帧的 [_startIfNotInPageScope] 共用同一道门禁：**已挂到路由上、但本页不是
  /// 所在 `Navigator` 的栈顶时不发 start**。两处是对称的——「本页所在的那一层
  /// 露出来了」不等于「本页露出来了」，还要它在自己那条路由栈里也在顶上。
  ///
  /// 没有这道门禁，「`PageView` 的一页里装了一条嵌套路由栈」会出错：栈里 push 了
  /// 第二层之后滑走再滑回，被盖住的第一层也会收到 start——它在划走时被 stop 过、
  /// `isAppeared` 已经是 false，幂等标志位挡不住。同理，宿主路由被别的路由盖住
  /// 期间用 `jumpToPage` 换页，换过去的那一页也不该当场 start。
  ///
  /// 被挡掉的页不会就此失联：上层 pop 时 [_checkNotifyPageStart] /
  /// [_checkNotifyPageResume] 会照常补发，它们那一侧的门禁是 [_isCurrentPage]。
  ///
  /// 没有 `ModalRoute` 的页面 `isCurrent` 恒为 false，所以先判 `isAttached`——
  /// 否则会把不在路由里的宿主永久挡死。
  void _notifyPageIndexShow() {
    if (_visibility.isCovered) {
      return;
    }
    _notifyPageStart();
  }

  /// 本页是不是「可以接收路由事件」的那一页。关掉 [observePageIndex] 时恒为
  /// true，规则见 [FlPageIndexDelegate.isCurrentPage]。
  bool get _isCurrentPage => _pageIndexDelegate.isCurrentPage;

  void _checkNotifyPageStart() {
    if (!_isCurrentPage) {
      return;
    }
    _notifyPageStart();
  }

  /// 收到路由 resume（上层弹窗被 pop）。
  ///
  /// 尚未 appeared 时走 [_checkNotifyPageStart] 补发 start + resume，而不是
  /// 丢弃：页面可能在首帧就被同一帧 push 的弹窗盖住，被
  /// [_startIfNotInPageScope] 的栈顶判断挡掉了 start，此刻弹窗关闭正是它第一次
  /// 真正露面。`_didBecomeVisible` 已保证走到这里时本页确实是栈顶。
  void _checkNotifyPageResume() {
    if (_visibility.isAppeared) {
      _visibility.resume();
      return;
    }
    _checkNotifyPageStart();
  }

  void _checkNotifyPagePause() {
    if (_visibility.isAppeared) {
      _visibility.pause();
    }
  }

  void _checkNotifyPageStop() {
    if (!_isCurrentPage) {
      return;
    }
    _notifyPageStop();
  }

  /// 发一个生命周期事件：先调对应的模板回调，再把枚举值送到统一出口
  /// [onLifecycleStateChanged]。
  ///
  /// **两次调用各自独立 guard**，这是本 mixin 不漏发回调的关键：两者都是外部
  /// 代码，模板回调抛异常不该让统一出口收不到这个事件（`FlPageLifecycleView`
  /// 与 `FlPageControllerMixin` 只从统一出口拿事件，丢了就是彻底丢了），
  /// 反过来也一样。异常会照常上报，只是不再牵连调用链的其余部分，
  /// 见 [FlLifecycleGuard]。
  void _emit(VoidCallback callback, FlLifecycleState state) {
    FlLifecycleGuard.run(callback);
    FlLifecycleGuard.run(() => onLifecycleStateChanged(state));
  }

  /// 首帧回调，幂等。
  ///
  /// 抽出来是为了让 [_notifyPageStart] 能兜底补发：PageView 子页的 start 走
  /// 帧末队列，而队列的回调可能比本页自己的首帧回调注册得更早（同一帧里前一页
  /// 先排了队），不兜底的话 start 会跑到 [onPagePostFrame] 前面去。
  void _notifyPostFrame() {
    if (_hasPostFrame) {
      return;
    }
    _hasPostFrame = true;
    _emit(onPagePostFrame, FlLifecycleState.onPagePostFrame);
  }

  /// 已从树上摘下或已销毁时什么也不做，见 [FlPageVisibilityState.isDetached]。
  void _notifyPageStart() => _visibility.start();

  void _notifyPageStop() => _visibility.stop();

  // ── 页面生命周期回调模板（子类覆写） ───────────────────────────────

  /// 页面初始化（`State.initState`），详见 [FlLifecycleState.onPageInit]。
  ///
  /// 此时 `context` 还不能访问 `InheritedWidget`，也拿不到 `ModalRoute`。
  /// 适合创建 Controller、初始化不依赖 context 的成员。
  @protected
  void onPageInit() {}

  /// 依赖就绪、已拿到 `ModalRoute`，详见
  /// [FlLifecycleState.onPageContextReady]。
  ///
  /// 这是最早能读到 [routeName] / [arguments] 的时机，两者也直接作为参数传入。
  /// 页面不处于任何路由中时**永不触发**。
  @protected
  void onPageContextReady(String? routeName, Object? arguments) {}

  /// 首帧渲染完成，详见 [FlLifecycleState.onPagePostFrame]。
  ///
  /// 布局与绘制已完成，可安全读取 `RenderObject` 与尺寸。**一定早于**首帧的
  /// [onPageStart]，因此这里量好的尺寸在 start 里可以直接用。
  @protected
  void onPagePostFrame() {}

  /// 热重载（`State.reassemble`），**仅 Debug 模式**，
  /// 详见 [FlLifecycleState.onPageReassemble]。
  @protected
  void onPageReassemble() {}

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

  /// 页面变为可见，详见 [FlLifecycleState.onPageStart]。
  ///
  /// 幂等，发出后会**立即接着发出** [onPageResume]。被弹窗遮挡后再关闭
  /// **不会**重新触发本回调（页面从未 stop 过），那种情况只有 [onPageResume]。
  @protected
  void onPageStart() {}

  /// 页面变为可交互，详见 [FlLifecycleState.onPageResume]。
  ///
  /// 幂等。适合恢复动画 / 视频、恢复轮询、刷新数据、埋点页面曝光。
  @protected
  void onPageResume() {}

  /// 入场转场动画结束（`AnimationStatus.completed`），适合把重量级操作推迟到这里。
  ///
  /// **可能触发两次**（iOS 侧滑返回拖到一半放弃），放在这里的请求、埋点须自行幂等。
  ///
  /// 详见 `FlLifecycleState.onPageEnterAnimationEnd`。
  @protected
  void onPageEnterAnimationEnd() {}

  /// 退场转场动画开始（`AnimationStatus.reverse`）。
  ///
  /// iOS 侧滑返回在松手、确定返回时才发出（开始拖动时收到的是 enterStart），不可逆操作仍建议放在
  /// [onPageLeaveAnimationEnd] 或 [onPageDispose]。与 [onPageStop] 相互独立，先后顺序
  /// 不作保证。
  ///
  /// 详见 `FlLifecycleState.onPageLeaveAnimationStart`。
  @protected
  void onPageLeaveAnimationStart() {}

  /// 页面失去交互焦点，但**可能仍然可见**，
  /// 详见 [FlLifecycleState.onPagePause]。
  ///
  /// 幂等。被 `PopupRoute` 盖住时只发本回调、不发 [onPageStop]——此刻页面还看得
  /// 见，要判断可见性用 [isPageAppeared]。适合暂停动画 / 视频、停止计时器。
  ///
  /// Widget 被移出树时也会随 [onPageStop] 一起补发，见那里的说明。
  @protected
  void onPagePause() {}

  /// 页面完全不可见，详见 [FlLifecycleState.onPageStop]。
  ///
  /// 幂等，且发出前会先自动补发 [onPagePause]，因此 pause / stop 总是成对。
  ///
  /// Widget 被移出树时（条件渲染、不保活的翻页子页被翻走、tab 内容被替换），
  /// 本回调在 `State.deactivate` 里补发：此时仍可用 `context` 查
  /// `InheritedWidget`，回调里调用 [setState] 也不会抛（只执行赋值、不再请求重建）。
  /// 带 `GlobalKey` 的 Widget 换父节点时同样会经过这里，随后重新收到
  /// [onPageStart] / [onPageResume]。
  @protected
  void onPageStop() {}

  /// 退场转场动画结束（`AnimationStatus.dismissed`），页面确实退出了，适合放
  /// 不可逆操作。
  ///
  /// 详见 `FlLifecycleState.onPageLeaveAnimationEnd`。
  @protected
  void onPageLeaveAnimationEnd() {}

  /// 页面销毁（`State.dispose`），详见 [FlLifecycleState.onPageDispose]。
  ///
  /// 这是**最后一个事件**，其后不会再发出任何生命周期事件。
  /// 适合释放自建的 Controller / Stream / 定时器。
  @protected
  void onPageDispose() {}

  /// App 进入 `AppLifecycleState.resumed`——**原始状态，不做过滤**：下拉通知栏后
  /// 收起、来电挂断这类没有真正离开 App 的中断也会触发。只要「真的从后台回来」
  /// 请用 [onAppForeground]。
  ///
  /// 详见 `FlLifecycleState.onAppResume`。
  ///
  /// 需要 [observeAppLifecycle] 为 true 才会发出。
  @protected
  void onAppResume() {}

  /// App 进入 `AppLifecycleState.inactive`（可见但不可响应输入的临时中断），
  /// 收到时还判断不了接下来是回前台还是进后台。
  ///
  /// 详见 `FlLifecycleState.onAppInactive`。
  ///
  /// 需要 [observeAppLifecycle] 为 true 才会发出。
  @protected
  void onAppInactive() {}

  /// App 进入 `AppLifecycleState.paused`（已不可见）。
  ///
  /// 详见 `FlLifecycleState.onAppPause`。
  ///
  /// 需要 [observeAppLifecycle] 为 true 才会发出。
  @protected
  void onAppPause() {}

  /// App 真正回到前台——**过滤后**的事件，
  /// 详见 [FlLifecycleState.onAppForeground]。
  ///
  /// 只有完整经历过 `paused` 再回来才发出，`inactive → resumed` 这类短暂中断
  /// 会被过滤掉。适合回到前台刷新列表、重新校验登录态、恢复轮询。
  ///
  /// 需要 [observeAppLifecycle] 为 true 才会发出。页面创建时 App 已在前台的，
  /// **不会**收到初始事件，因此不要用它判断当前在不在前台——那请读
  /// [isForeground]。
  @protected
  void onAppForeground() {}

  /// App 进入后台——过滤后的事件，详见 [FlLifecycleState.onAppBackground]。
  ///
  /// 时机等同于 [onAppPause]。会广播给所有存活页面，包括当前不可见的页面。
  ///
  /// 需要 [observeAppLifecycle] 为 true 才会发出。
  @protected
  void onAppBackground() {}

  /// 所有生命周期事件的统一出口：上面每个回调执行完之后，都会再以对应的
  /// [FlLifecycleState] 调用一次本方法。
  ///
  /// 适合做统一埋点，或把事件转发给 Controller（配合
  /// `FlPageControllerMixin.onLifecycleChanged`）。覆写时**必须调 `super`**
  /// （已标注 `@mustCallSuper`）。
  ///
  /// 不含路由参数与 `PageView` 页码变化——它们不属于 [FlLifecycleState]，
  /// 分别走 [onPageContextReady] 与 [onPageIndexChanged]。
  @protected
  @mustCallSuper
  void onLifecycleStateChanged(FlLifecycleState state) {}

  /// PageView 页码发生变化，参数为 (旧页码, 新页码)。
  ///
  /// **需要 [observePageIndex] 为 true**，且仅在 [isInPageScope] 为 true 时触发。
  /// 开关关掉时 [isInPageScope] / [pageIndex] / [currentPageIndex] 照样能读，
  /// 但本回调不会发出——只读模式不监听 Scope 的推送。
  ///
  /// 只反映**本页所在那一层**的翻页：嵌套时
  /// 外层换页不会从这里报出来，要听外层就把宿主挂在外层的 `FlPageIndexScope` 下。
  ///
  /// 三条约定：
  ///
  /// - **同一对参数**。本层每个已挂载的页收到的 `(from, to)` 完全一致，包括刚
  ///   切过去的那一页——旧页码记在层上而不是各自页上。已经被移出视口销毁的页自然
  ///   收不到，需要每页都收就配合 `keepAlive`。
  /// - **一次报到位**。`animateToPage(0 → 4)` 报的是 `(0, 4)`，不会把途中的
  ///   1 / 2 / 3 逐级报出来，见 `FlPageIndexScope` 的「提交时机」一节。
  /// - **不补发**。本层第一次确定页码时不发（没有「旧页码」）；在某次换页
  ///   **之后**才挂上来的宿主也不会补发那一次——`jumpToPage` 落地后才建出来的
  ///   新当前页、页面里后插进来的 `FlPageLifecycleView` 都属于这种。要的是
  ///   「本页成了当前页」这个信号，请用 [onPageStart]，它在这些情形下照常触发。
  @protected
  void onPageIndexChanged(int from, int to) {}

  // ── RouteAware 框架路由生命周期，不允许子类重写 ─────────────────────

  @internal
  @override
  @nonVirtual
  void routePageStart() {
    _checkNotifyPageStart();
  }

  @internal
  @override
  @nonVirtual
  void routePageResume() {
    _checkNotifyPageResume();
  }

  @internal
  @override
  @nonVirtual
  void routePagePause() {
    _checkNotifyPagePause();
  }

  @internal
  @override
  @nonVirtual
  void routePageStop() {
    _checkNotifyPageStop();
  }

  // ── App 生命周期原始状态 ─────────────────────────────────────────

  /// 原始的 [AppLifecycleState] 变化，包括不发细分回调的 `hidden` / `detached`。
  ///
  /// `super` 负责把它翻译成 [onAppResume] / [onAppInactive] / [onAppPause]，
  /// 因此覆写时**必须调 `super`**（已标注 `@mustCallSuper`），先调 super 时细分
  /// 回调早于覆写里的代码。需要 [observeAppLifecycle] 为 true 才会发出。
  ///
  /// `FlAppLifecycleMixin` 的同名方法不需要调 `super`：那边的细分回调不经过它。
  @mustCallSuper
  @protected
  void appLifecycleChanged(AppLifecycleState state) {
    final event =
        FlAppLifecycleDelegate.select<(VoidCallback, FlLifecycleState)>(
          state,
          resumed: (onAppResume, FlLifecycleState.onAppResume),
          inactive: (onAppInactive, FlLifecycleState.onAppInactive),
          paused: (onAppPause, FlLifecycleState.onAppPause),
        );
    if (event != null) {
      _emit(event.$1, event.$2);
    }
  }
}
