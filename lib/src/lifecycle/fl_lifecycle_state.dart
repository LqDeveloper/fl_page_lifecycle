/// 页面 / App 生命周期事件枚举
///
/// 由 `FlPageLifecycleMixin.onLifecycleStateChanged` 发出。
/// 每个枚举值与 Mixin 中同名的 `protected` 回调一一对应，
/// **回调方法先执行，随后才发出对应枚举值**。
///
/// ## 典型时序
///
/// 普通页面 push 进入（非 PageView）：
/// ```
/// onPageInit → onPageContextReady → onPageEnterAnimationStart(不保证，见该事件)
///            → onPagePostFrame → onPageStart → onPageResume
///            → onPageEnterAnimationEnd
/// ```
/// 注意 `onPagePostFrame` **先于** `onPageStart` / `onPageResume` 发出——
/// 两者都在首帧回调里，`_notifyPageStart` 会先补发 postFrame，
/// 因此可以在 postFrame 里量好尺寸，start 里直接用。
///
/// 应用的首个页面（`home`）没有转场动画，两个 EnterAnimation 事件都不会发出。
///
/// 被新页面覆盖后再返回：
/// ```
/// onPagePause → onPageStop  ...  onPageStart → onPageResume
/// ```
///
/// 被弹窗覆盖后再关闭（「弹窗」指 `PopupRoute`，以及 `opaque: false` 的
/// 非不透明路由——两者盖上来时下层页面都仍在屏幕上，下文同）：
/// ```
/// onPagePause  ...  onPageResume
/// ```
///
/// 自身 pop 退出：
/// ```
/// onPageLeaveAnimationStart → onPagePause → onPageStop
///                           → （下层页面的 onPageStart → onPageResume）
///                           → onPageLeaveAnimationEnd → onPageDispose
/// ```
/// 下层页面的 start 发生在动画**开始**时，不等动画播完。
/// 其中 `onPageLeaveAnimationStart` 与 `onPagePause` / `onPageStop`
/// 都发生在动画开始的那一刻，三者的先后顺序不作保证。
///
/// iOS 侧滑返回（Cupertino 风格的返回手势）：
/// ```
/// 开始拖动：        onPageEnterAnimationStart
/// 拖到一半放弃：    → onPageEnterAnimationEnd
/// 松手、确定返回：  → 与上面「自身 pop 退出」相同，从 onPageLeaveAnimationStart 开始
/// ```
/// 开始拖动时收到的是**入场**开始，不是退场开始：手势直接改动画的值，
/// `AnimationController` 沿用入场时的方向（forward），状态从 `completed` 变成
/// `forward`。放弃时没有 pop，不会发出 pause / stop。松手决定返回时手势调用
/// `Navigator.pop`，此后与点返回键一样，`onPageLeaveAnimationStart` 在松手那一刻
/// 发出。以上是 Flutter 3.47 的实测行为，取决于框架实现，不是契约。
/// `onPageDispose` 是最后一个事件，其后不会再发出任何生命周期事件。
enum FlLifecycleState {
  /// 页面初始化 —— `State.initState` 中发出。
  ///
  /// 此时 App 前后台流已订阅完成，但 `context` 尚不能安全访问
  /// `InheritedWidget`（如 `Theme.of` / `MediaQuery.of`），
  /// 也拿不到 `ModalRoute`，`routeName` / `arguments` 仍为 null。
  ///
  /// 适合：创建 Controller、初始化不依赖 context 的成员。
  /// 整个生命周期中只发出一次，且一定是第一个事件。
  onPageInit,

  /// 依赖就绪 —— 首次 `didChangeDependencies` 且成功拿到 `ModalRoute` 时发出。
  ///
  /// 此刻已完成三件事：向 `FlRouteObserver` 注册订阅、缓存 `ModalRoute`、
  /// 绑定路由转场动画监听。因此这是最早能读取
  /// `routeName` / `arguments` 的时机。
  ///
  /// 只发出一次（由 `_didRunOnContextReady` 保证），后续因
  /// `InheritedWidget` 变更导致的 `didChangeDependencies` 不会重复发出。
  ///
  /// **不会发出的情况**：`ModalRoute.of(context) == null`，
  /// 即页面不处于任何路由中（例如作为普通子 Widget 嵌入）。
  /// 此时失效的只有**由路由变化驱动的**那部分：被覆盖 / 被揭开时的
  /// start / resume / pause / stop，以及两个转场动画事件。
  ///
  /// 首帧的 [onPageStart] / [onPageResume] 与移出树时（`State.deactivate`）补发的
  /// [onPagePause] / [onPageStop] **照常发出**——首帧的可见性门禁只在
  /// 已拿到 `ModalRoute` 时才生效。因此把 mixin 混入一个不在路由中的
  /// Widget 仍然有意义：能拿到「这个 Widget 活着的这段时间」的成对启停。
  onPageContextReady,

  /// 首帧渲染完成 —— `WidgetsBinding.addPostFrameCallback` 中发出。
  ///
  /// 此时布局与绘制已完成，可安全读取 `RenderObject`、控件尺寸与位置。
  ///
  /// **一定早于首帧的 [onPageStart] / [onPageResume]**，两种场景都如此：
  /// 非 PageView 场景在同一个首帧回调里先发本事件再发 start；PageView 子页的
  /// start 走帧末队列，同样排在其后。因此宿主可以在 [onPageStart] 里直接用上
  /// 本回调里量到的尺寸。
  ///
  /// 若页面在首帧到来前就被 dispose，本事件不会发出。
  onPagePostFrame,

  /// 热重载 —— `State.reassemble` 中发出，**仅 Debug 模式**。
  ///
  /// Release / Profile 模式下永远不会发出。
  /// 适合：调试期重建缓存、重置调试状态。
  onPageReassemble,

  /// 入场转场动画开始播放 —— 路由动画进入 `AnimationStatus.forward`。
  ///
  /// **首次 push 入场时收不收得到，取决于路由所在的 Navigator**：
  ///
  /// - **收得到**：`PageRoute`（`MaterialPageRoute` / `CupertinoPageRoute` 等）
  ///   push 到挂了 `HeroController` 的 Navigator 上——`MaterialApp` /
  ///   `CupertinoApp` 的根 Navigator 默认就有。Hero 动画要先在屏幕外布局一帧，
  ///   这一帧里 `ModalRoute.animation` 暂时指向一条恒为 `completed` 的动画；
  ///   监听器正是在这一帧（[onPageContextReady]）绑上的，随后切回真正的转场
  ///   动画，状态由 `completed` 变成 `forward`，于是发出本事件，时机早于
  ///   [onPagePostFrame]。
  /// - **收不到**：没有 `HeroController` 的嵌套 Navigator（没包
  ///   `HeroControllerScope`）里的页面，以及 dialog、bottom sheet 这类
  ///   `PopupRoute`。Navigator 在 `didPush` 里同步把动画推进到 `forward`，
  ///   监听器绑上时状态已经是 `forward`，没有变化可报。
  ///
  /// 这是 Flutter 内部时序的副作用，不是契约，以后的版本可能变化。
  /// **不要依赖它做首屏逻辑**：需要「入场开始」这个时机请用 [onPageInit]
  /// 或 [onPageContextReady]；需要「入场结束」用 [onPageEnterAnimationEnd]，
  /// 它在上面两种情况下都会发出。
  ///
  /// 除首次入场外，**iOS 侧滑返回开始拖动时**也会收到本事件：手势直接改动画的
  /// 值，方向沿用入场时的 `forward`，状态由 `completed` 变回 `forward`。所以它
  /// 在这里的意思是「用户开始往外拖」，不是页面在入场。拖到一半放弃，随后是
  /// [onPageEnterAnimationEnd]；松手确定返回，随后是 [onPageLeaveAnimationStart]。
  ///
  /// 与 [onPageStart] 无关：本事件只反映路由转场动画的状态，
  /// 不参与可见性状态机，也没有任何幂等保证。
  onPageEnterAnimationStart,

  /// 页面变为可见。
  ///
  /// 内部由 `isAppeared` 标志位保证幂等：已处于可见状态时重复触发不会再发出
  /// 本事件；若此刻页面处于 pause，只补发一次 [onPageResume]（见该事件的
  /// 触发来源）。发出后会**立即接着发出** [onPageResume]。
  ///
  /// 触发来源：
  /// - 首帧渲染完成（非 PageView 场景，页面首次显示）
  /// - 上层普通页面 pop（`FlRouteObserver.didPop`，被 pop 的不是 `PopupRoute`）
  /// - 上层页面被 `removeRoute` 移除（`didRemove`）
  /// - PageView 场景：翻页**停**在 `pageIndex` 对应的页上。是停下来的那一刻
  ///   而不是滑过半页的那一刻，被 `animateToPage` 掠过去的中间页因此不会触发，
  ///   见 `FlPageIndexScope` 的「提交时机」一节
  ///
  /// **不触发**：上层被 push 的是 `PopupRoute`（弹窗）时，
  /// 下方页面从未 stop 过，因此关闭弹窗只会发 [onPageResume]。
  onPageStart,

  /// 页面变为可交互（获得焦点）。
  ///
  /// 内部由 `isResumed` 标志位保证幂等。
  /// 适合：恢复动画、恢复计时器、刷新数据、埋点页面曝光。
  ///
  /// 触发来源：
  /// - 紧随 [onPageStart] 之后自动发出
  /// - 上层 `PopupRoute`（dialog / bottomSheet 等）被 pop，
  ///   且本页仍处于可见状态（`isAppeared == true`）
  /// - 弹窗开着时被 `pushReplacement` / `pushAndRemoveUntil` 换成普通路由，
  ///   该路由随后被 pop：本页从未 stop 过，此刻收到的路由事件是 start，
  ///   按 resume 补发，[onPageStart] 不会重复发出
  onPageResume,

  /// 入场转场动画播放完毕 —— 路由动画进入 `AnimationStatus.completed`。
  ///
  /// 监听器在 [onPageContextReady] 时绑定到 `ModalRoute.animation`，
  /// 因此 `ModalRoute` 为 null 或 `animation` 为 null 时不会发出。
  ///
  /// 适合：把重量级操作（大图解码、复杂列表构建、自动弹出的引导层）
  /// 推迟到转场动画结束后执行，避免掉帧。
  ///
  /// 可能重复发出：iOS 侧滑返回手势中途放弃时，动画会
  /// `completed → forward → completed`，本事件会再次发出。因此放在这里的网络请求、
  /// 埋点上报**必须自己做幂等或去重**——否则一个常见的 iOS 手势就会让它执行两遍。
  onPageEnterAnimationEnd,

  /// 页面失去交互焦点，但**可能仍然可见**。
  ///
  /// 内部由 `isResumed` 标志位保证幂等：未处于 resume 状态时不发出。
  /// 适合：暂停动画 / 视频、停止计时器、结束页面停留时长统计。
  ///
  /// 触发来源：
  /// - 上层 push 了 `PopupRoute`（弹窗、bottomSheet、PopupMenu）——
  ///   此时页面依然可见，**只**发出本事件，不会发出 [onPageStop]
  /// - 作为 [onPageStop] 的前置步骤自动发出（见下）
  /// - Widget 被移出树时（`State.deactivate`），若页面仍处于 resume 状态则补发，
  ///   见 [onPageStop]
  onPagePause,

  /// 页面完全不可见。
  ///
  /// 内部由 `isAppeared` 标志位保证幂等。
  /// **发出前会先自动补发 [onPagePause]**（若当前仍处于 resume 状态），
  /// 因此订阅者总能拿到成对的 pause / stop。
  ///
  /// 触发来源：
  /// - 上层 push 了普通页面（非 `PopupRoute`）
  /// - 自身被 pop（`didPop`）
  /// - 自身被 `removeRoute` 移除（`didRemove`）
  /// - 自身被 `pushReplacement` 替换（`didReplace` 的 oldRoute）
  /// - PageView 场景：翻页停在了别的页上（同上，是停下来的那一刻；半途放弃的
  ///   拖动不会触发）
  /// - Widget 被移出树时（`State.deactivate`），若页面仍处于可见状态则补发
  ///
  /// **最后一种来源**：条件渲染、不保活的翻页子页被翻走、tab 内容被替换，走的都是
  /// 它。补发放在 `deactivate` 而不是 `dispose`，所以回调里仍可用 `context` 查
  /// `InheritedWidget`；回调里的 `setState` 由 mixin 兜住，只执行赋值、不再请求
  /// 重建，不会抛。带 `GlobalKey` 的 Widget 换父节点时也会经过这里，随后重新收到
  /// [onPageStart] / [onPageResume]。
  onPageStop,

  /// 退场转场动画开始播放 —— 路由动画进入 `AnimationStatus.reverse`。
  ///
  /// 触发来源：
  /// - 自身被 pop / `maybePop`，退场动画开始反向播放；
  /// - iOS 侧滑返回手势**松手、确定返回**的那一刻（手势调用 `Navigator.pop`，
  ///   之后与点返回键相同）。**开始拖动时不发本事件**，发的是
  ///   [onPageEnterAnimationStart]；拖到一半放弃则一直不发。
  ///
  /// 时机上与 [onPageStop] 基本同时（`didPop` 在动画**开始**时发出 stop），
  /// 但两者互相独立，先后顺序不作保证。
  ///
  /// 释放资源、上报离开埋点这类不可逆操作仍建议放在 [onPageLeaveAnimationEnd] 或
  /// [onPageDispose]：本事件只反映动画状态，自定义转场或以后的 Flutter 版本里
  /// 动画可能中途折返，那时它之后未必跟着 [onPageLeaveAnimationEnd]。
  ///
  /// 同样依赖 [onPageContextReady] 时绑定的动画监听器，
  /// 无 `ModalRoute` 或无 `animation` 时不发出。
  onPageLeaveAnimationStart,

  /// 退场转场动画播放完毕 —— 路由动画进入 `AnimationStatus.dismissed`。
  ///
  /// 时序上位于 [onPageStop] 之后、[onPageDispose] 之前：
  /// `didPop` 在动画**开始**时就发出 [onPageStop]，动画播完才发出本事件，
  /// 随后 Navigator 才拆除 Widget 树触发 dispose。
  ///
  /// 同样依赖 [onPageContextReady] 时绑定的动画监听器，
  /// 无 `ModalRoute` 或无 `animation` 时不发出。
  onPageLeaveAnimationEnd,

  /// 页面销毁 —— `State.dispose` 中发出。
  ///
  /// 发出顺序：先取消 App 前后台订阅，再补发 [onPagePause] / [onPageStop]
  /// （若仍可见），然后从 `FlRouteObserver` 注销并解绑转场动画监听、
  /// 取消 PageView 可见性订阅，最后发出本事件。
  ///
  /// 补发早于注销是有意的：因此 `routeName` / `arguments` 在 [onPageStop]
  /// 里仍然可读，到本事件时已经是 null。
  ///
  /// 这是**最后一个事件**，其后不会再发出任何生命周期事件。
  /// 适合：释放 Controller、关闭自建的 Stream / 定时器。
  onPageDispose,

  /// App 进入 `AppLifecycleState.resumed` —— **原始状态，不做任何过滤**。
  ///
  /// 每次系统回到 resumed 都会发出，包括下拉通知栏后收起、
  /// 来电挂断、控制中心关闭这类未真正离开 App 的短暂中断。
  ///
  /// 与 [onAppForeground] 的区别：本事件更频繁、更"生"。
  /// 需要精确响应中断恢复（如视频续播）用本事件；
  /// 需要"真的从后台回来才刷新数据"用 [onAppForeground]。
  ///
  /// 会广播给**所有存活的页面**，包括当前不可见的页面。
  onAppResume,

  /// App 进入 `AppLifecycleState.inactive` —— 原始状态，不做过滤。
  ///
  /// 表示 App 可见但不可响应输入的临时中断：
  /// iOS 来电 / 控制中心 / App Switcher，Android 多任务键 / 下拉通知栏。
  ///
  /// 典型序列 `resumed → inactive → resumed`（未真正离开 App）
  /// 或 `resumed → inactive → hidden → paused`（进入后台）。
  /// 收到本事件时**无法判断**后续走向，需要等待下一个状态。
  ///
  /// 适合：立即暂停视频播放、隐藏敏感信息（App Switcher 截图前）。
  onAppInactive,

  /// App 进入 `AppLifecycleState.paused` —— 原始状态，不做过滤。
  ///
  /// 表示 App 已不可见（进入后台）。
  /// iOS `applicationDidEnterBackground`，Android `Activity.onStop`。
  ///
  /// 适合：释放不可见资源、暂停动画、停止定时器、持久化草稿。
  ///
  /// 注意 `AppLifecycleState.hidden` 与 `detached` **不会**产生任何
  /// 枚举事件（内部 switch 走 default 分支忽略）。
  onAppPause,

  /// App 真正回到前台 —— **过滤后**的前后台事件。
  ///
  /// 由 `FlLifecycleManager.stream` 发出 `true` 时触发。
  /// 与 [onAppResume] 的关键区别：只有完整经历过
  /// `paused`（真正进入后台）再回来才发出，
  /// `inactive → resumed` 这类短暂中断会被过滤掉。
  ///
  /// 订阅时 App 已在前台的，**不会**补发初始事件——这是事件不是状态，
  /// 判断当前在不在前台请读 `isForeground`。唯一的例外是订阅早于 App 的
  /// 首次 resumed（冷启动极早期），那一次 resumed 会发出。
  ///
  /// 适合：回到前台刷新列表、重新校验登录态、恢复轮询。
  onAppForeground,

  /// App 进入后台 —— 过滤后的前后台事件。
  ///
  /// 由 `FlLifecycleManager.stream` 发出 `false` 时触发，
  /// 时机等同于 [onAppPause]（`AppLifecycleState.paused`）。
  ///
  /// `detached` 时**不会**重复发出（进入 paused 时已发过一次）。
  ///
  /// 会广播给所有存活页面，包括当前不可见的页面。
  onAppBackground;

  /// 是否为 App 维度的事件
  bool get isAppEvent => const <FlLifecycleState>{
    FlLifecycleState.onAppForeground,
    FlLifecycleState.onAppBackground,
    FlLifecycleState.onAppResume,
    FlLifecycleState.onAppInactive,
    FlLifecycleState.onAppPause,
  }.contains(this);
}
