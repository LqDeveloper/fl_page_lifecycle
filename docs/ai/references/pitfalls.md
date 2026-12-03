# 排错（按症状查，编号被脚本输出引用，勿改）

| # | 症状 | 原因 | 改法 |
|---|---|---|---|
| 1 | 四个可见性回调全不来，动画回调正常；或只有某些页面不来 | 漏注册观察者，不抛异常；debug 提示每进程只打一遍 | 根挂 `FlRouteObserver()`，每个嵌套 `Navigator` 各挂新 `FlRouteObserverProxy()`，见 `sc-route.md` §9 |
| 2 | 弹 dialog/bottomSheet 时资源被误释放 | 用了 `isCurrent`，任何路由压上来它都是 false | 可见用 `isPageAppeared`，可交互用 `isPageResumed` |
| 3 | 事件收到两遍，或某个状态机完全不跑 | 叠加了库里多个入口 mixin | 只留 `FlPageLifecycleMixin`；App 事件开 `observeAppLifecycle`，动画回调它本来就有 |
| 4 | 子页首帧全部 start / 子页可见性永远不变 | 包了 Scope 没开 `observePageIndex` / 开了没包 | 两处都做；`controller` 只收三种类型；一个 `PageController` 别给多个 `PageView` 共用 |
| 5 | debug 断言「开关被改」 | 开关取值跟着 widget/state 变了 | 返回字面常量；条件行为放回调里判断 |
| 6 | `onAppResume` 等不来 / 自己叠的埋点 mixin 不生效 | 在 `FlPageLifecycleMixin` 上重写 `onLifecycleStateChanged` 或 `appLifecycleChanged` 漏了 `super` | 补 `super`；通常重写具体回调即可，不必重写这两个（`FlAppLifecycleMixin` 的 `appLifecycleChanged` 不需要 `super`） |
| 7 | 订阅数随重建增长，或第二次订阅无效 | `observeEvent` 写在 `build`/`onPageResume` 里；闭包字面量无法去重 | 只在 `initState` 调一次，传方法引用 |
| 8 | 某页 pop 后所有页面的事件/订阅失活 | 调了进程级的 `FlGlobalEventBus.destroy()` 或 `FlLifecycleManager.cancel()` | 页面里别调，mixin 已自动清理；它们只用于测试 tearDown（两者都标了 `@visibleForTesting`，业务代码调用会被 analyzer 报出） |
| 9 | `FlPageControllerMixin` 一个回调都不来 | 它不订阅任何东西；或 `onPageContextReady` 签名写成了 `(String?, Object?)` | 页面转发 `onLifecycleChanged` + `setupRouteInfo`；Controller 上签名是 `(BuildContext? context)`，见 `sc-arch.md` §12 |
| 10 | `try/catch` 抓不到回调里的异常；或日志里出现 library 为 `fl_page_lifecycle` 的异常，说明是「统计页面停留时长时」「释放 FlPageIndexScope 时」 | 每次分发都有守卫，异常走 `FlutterError.reportError`（library `fl_page_lifecycle`；四个动画回调由 Flutter 自己兜，library 是 Flutter 的）。停留计时、Scope 释放时调到的宿主代码（`routeNameResolver` / `routeKindResolver`、自己实现的 `controller`）抛异常同样被兜住上报，不外溢，也不会把页面留在内存里 | 可能失败的操作在回调里自己包 `try/catch`；后两种说明照着上报里的堆栈修宿主那一侧：resolver 别抛异常，自己实现的 `ValueListenable<int>` 在销毁后 `removeListener` 也要能安全调用 |
| 11 | `onPageDispose` 里 `routeName` 是 null | dispose 顺序：补发 pause/stop → 注销路由 → 发 dispose | 在 `onPageStop` 读，或 `onPageContextReady` 时存字段 |
| 12 | 切内层 tab 收不到 start/stop，外层正常 | 嵌套时漏包内层容器，本页静默绑到外层 Scope（debug 提示一次，允许误报） | 每层容器都 `wrapChildren`；页内轮播本该跟外层走的可忽略提示 |
| 13 | `animateToPage` 掠过的页没埋点 / 翻页事件晚一拍 | 设计如此：滚动容器停稳才提交 | 要划走瞬间响应就配合路由事件或自己听控制器 |
| 14 | `onPageIndexChanged` 没收到 / 不是相邻页码 | 首次确定页码不发；换页后才挂载的宿主不补发；只报本层；`0→4` 一次报 `(0, 4)` | 要「本页成了当前页」用 `onPageStart` |
| 15 | debug 断言 `observer.navigator == null` | 同一 observer 实例挂了两个 `Navigator` | 嵌套的每个各 new 一个 `FlRouteObserverProxy()` |
| 16 | `IndexedStack` 子页可见性不对且无任何提示 | 漏包 Scope；漏包诊断只认 `PageView`/`TabBarView` | `FlPageIndexScope.wrapChildren`，见 `sc-index.md` §16 |
| 17 | 划回 tab 只有栈顶页复活 | 设计如此：页码驱动的页面不是本栈栈顶时不发 start，盖住它的路由 pop 后补上 | 无需处理，见 `sc-route.md` §17 |
| 18 | 订阅了却一条停留事件都收不到 | 听的是 `events`（它只有切换事件）；或 `stayEventsEnabled` 关着；或停留还没结束（**结束时**才发）；或所在 `Navigator` 没挂观察者、子页没包 Scope | 用 `on<FlPageStayEvent>()`，两族一起要用 `on<FlTrackEvent>()`；查开关与第 1 条的注册，见 `sc-arch.md` §20 |
| 19 | 停留时长对不上：比预期长、是 0、同一个页面出现好几条 | dialog / bottom sheet 盖住不算离开，时间连着算；每被盖住、切走、退后台一次各结一条；时长是 `endTime - startTime`，取系统时间，停留期间系统时间被往回调会报 0；一帧都没露面的（`popUntil` 路过、`animateTo` 掠过）不发 | 要总时长按名字自己累加，要「真的离开」筛 `reason == closed`；不要自己再刨后台时间或加时长阈值 |
| 20 | 关了开关还收到事件，或重新打开后少了一段时长 | 两个开关各管一族，关 `changeEventsEnabled` 不影响停留事件，反之亦然；关 `stayEventsEnabled` 时进行中的那一次直接丢弃、不补发，重新打开从那一刻重新计时 | 两族都不要就两个都关；设计如此，关着的那段不计入 |
| 21 | 加了停留事件后 `switch (event)` 报没有穷举，或 `events` 的回调里匹配不到停留事件 | `on<FlTrackEvent>()` / `on<FlPageStayEvent>()` 的 `switch` 要把 `FlPageRouteStayEvent`、`FlPopupRouteStayEvent`、`FlPageIndexStayEvent` 写全；`events` 的类型是 `FlPageEvent`，里面没有停留事件 | 按订阅的类型写全分支；`events` 上的旧 `switch` 不用动 |
| 22 | 路由事件的 `result` 总是 `null`，或在 `toMap()` 里找不到返回值 | `result` 只在 pop / remove / replace 时有值，push 恒为 `null`；`popUntil` 路过的、`pushAndRemoveUntil` 清掉的、没传返回值的也是 `null`；它和 `arguments` 一样**不进 `toMap()`**；replace 的返回值属于被换掉的那个路由（`previousRoute`） | 在 `on<FlRouteChangeEvent>()` 的监听里读 `e.result`，按 `e.action` 区分；页面自己要拿返回值用 `await Navigator.push(...)`，见 `sc-route.md` §19 |
| 23 | 明明给子页起了名字 / 给了 path，换页事件的 `to` 还是 `TabBarView_4`、`/home/PageView_7` 这样的默认值 | 手写 `FlPageIndexScope(path: ..., pageName: ...)` 时要等这一页挂载后才登记；`jumpToPage`、不带动画切 tab（`animationDuration: Duration.zero`）在目标页构建之前就提交了换页，查不到。也可能是 `paths` / `names` 里这一项本来就是 `null` | 改用 `wrapChildren(paths: [...], names: [...])` / `wrapItemBuilder(pathBuilder: ..., nameBuilder: ...)`，它们带着整层的表；检查列表与 `children` 一一对应。用 `to.isDefaultName` 可以在上报前发现漏起名的页 |
| 24 | 路由事件的 `from.path` 没带上当时的 tab，只有 `/home`；或明明停在某个 tab，`from.path` 却是 `/home` | 子页只在**从它里面发起**导航时才补：按的是页面自己（tab 外面）的按钮，或是没有点击的导航（定时器、回调里 push、深链）而最近那次按下落的页已经不在显示（比如横滑切 tab 后还没点新页），都只用路由自己的 path，这是设计如此。另外：那个 tab 既没给 path 也没起名；读的是停留事件（只到路由自己）；读的是刚 push 进来的路由；看的是 `from.name`（恒为路由名） | 从 tab 里面的按钮发起导航就会带上 tab；要让 tab 进 `path` 就用 `wrapChildren(paths:)` 给它 path（或 `names:` 起名），读 `e.from?.path`；tab 级停留用 `FlPageIndexStayEvent`，见 `sc-route.md` §19 |
| 25 | 路由事件的 `from.path` / `to.path` 是 `null`；或 `path` 里少了路由名后面的 `?token=…` | 那个路由没有名字：`Navigator.push(MaterialPageRoute(...))` 没设 `settings`、弹层没设 `routeSettings`、也没配 `routeNameResolver`。无名路由的 `path` 一律为 `null`——嵌套栈里的不借用外层 tab 的 path，里面有子页也不补，否则会和栈根页面同一个 path、或只剩和真路由撞名的裸 `/a`。路由名的 query / fragment 不进 `path`，是设计如此（`name` 里还在） | 给路由起名：`MaterialPageRoute(settings: const RouteSettings(name: '/detail'), ...)`，弹层 `showDialog(routeSettings: ...)`，或统一设 `FlPageTracker.instance.routeNameResolver`。要原样的路由名读 `name`，上报标识读 `path` |
| 26 | 首页（或启动时就在的 tab）一直没有停留事件 / 换页事件，后面打开的页面都正常；debug 控制台有一条「FlPageTracker 第一次被用到时，已经有路由进了栈…」 | `FlPageTracker` 第一次被用到时才接入页面生命周期，在那之前已经进栈的路由、已经挂载的子页不会被跟踪。订阅写在了某个页面的 `initState`、或 `runApp` 之后的异步初始化里 | 把第一次使用挪到 `main()` 里、`runApp` 之前：`FlPageTracker.instance.on<FlTrackEvent>().listen(...)`；暂时还没法订阅（要等 SDK 初始化）就先调一次 `FlPageTracker()`，之后再订阅 |
| 27 | iOS 侧滑返回一开始拖，首屏逻辑（放在 `onPageEnterAnimationStart` 里的请求、弹窗）又跑了一遍；或离开埋点放在 `onPageLeaveAnimationStart`，拖一半放弃时没报、真返回时又比预期晚 | iOS 侧滑开始拖动时手势直接改动画的值，方向沿用入场时的 forward，收到的是 **`onPageEnterAnimationStart`**，不是 leaveStart；拖一半放弃再收到 `onPageEnterAnimationEnd`；松手确定返回时才发 `onPageLeaveAnimationStart` → `onPageLeaveAnimationEnd`（Flutter 3.47 实测） | 首屏逻辑放 `onPageInit` / `onPageContextReady`，推迟的重活放 `onPageEnterAnimationEnd` 并自己做幂等；离开埋点、释放资源放 `onPageLeaveAnimationEnd` 或 `onPageDispose`；要「用户开始往外拖」这个时机，没有可靠回调，别用动画回调去猜 |
| 28 | 只在 **iOS 模拟器**上：App 刚启动就快速甩动列表后，点击全部没反应（没有水波纹、跳不了页），拖动却能滚；日志没有异常，重新启动进程也不好，回桌面再打开才恢复 | 与本库无关：模拟器注入的那次甩动丢了抬起事件，Flutter 一直认为有一根手指按着（`GestureBinding` 里残留一个触点），后续点击被吞掉。不含本库的纯 Flutter App 同样能复现 | 按 HOME 回桌面再打开 App；自动化测试里不要在启动后立刻注入快速甩动，先等首帧稳定。别为此去改生命周期代码 |

其他症状：`setState() called during build` → `sc-arch.md` §14；`popUntil` 后中间层闪一对 start/stop → `sc-route.md` §6。

## 易想反的三点

- **没有 `ModalRoute` 的 widget 混入 mixin 仍有事件**：首帧 start + resume 照发，pause + stop 在被移出树时补发。失效的只有路由驱动的转场、转场动画回调和 `onPageContextReady`。
- **`FlPageRouteMixin` 有幂等和补发**：start/stop 一次性，被移出树时补发。只有 `onRouteResume` / `onRoutePause` 不判重。它不管页码、没有统一出口。
- **已知缺口**：弹窗被 `pushReplacement` 换成页面，或弹窗不关直接在上面 push 页面，下层页面收不到 stop，`isPageAppeared` 仍为 true，直到上层 pop。要精确时长就先 `pop` 弹窗再 `push`。

## 选型与原生替代

**本库是页面级的。** 接入对象应当是路由页，或 `PageView` / `TabBarView` / `IndexedStack` 的子页。给页面里的普通 Widget（按钮、卡片、列表项）加生命周期回调，收到的只是所在页面的事件，「回调不来 / 来得不对」多半就是这个原因。判定办法见主文件第 2 节，`verify_api_names.py --only-diagnose` 会对这类接入给出 ⚠️。

本库不检测：widget 滚出视口、露出百分比（用 `visibility_detector`）；同一路由内被不透明 widget 盖住（都不检测）。信息流自动播视频两个一起用。

用户不装本库时如实说明原生方案的局限：

| 需求 | 原生替代 | 局限 |
|---|---|---|
| 页面可见性 | `RouteAware` + `RouteObserver` | 分不出弹窗覆盖；`pushAndRemoveUntil`/`popUntil` 给被盖住的页面误发事件；配对要自己保证 |
| App 前后台 | `didChangeAppLifecycleState` / `AppLifecycleListener` | 来电、下拉通知栏被当成回到前台 |
| 页码容器子页 | 自己听 `PageController`/`TabController` | 嵌套判定、停稳时机、配对都要自己写 |
