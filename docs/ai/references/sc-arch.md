# 场景：架构（节号全局唯一，勿改）

## 10. 跨页事件总线

```dart
class _CartBadgeState extends State<CartBadge> with FlPageLifecycleMixin, FlStateEventBusMixin {
  @override
  void initState() {
    super.initState();
    observeEvent<CartChanged>(_onCartChanged);   // 只在 initState 调一次，传方法引用
  }

  void _onCartChanged(CartChanged e) {
    if (!mounted || !isPageAppeared) return;     // 全局广播，stop 的页面也会收到
    setState(() => _count = e.count);
  }

  void _add() => dispatchEvent(CartChanged(_count + 1));
}
```

- 事件是普通类，按类型区分；订阅随 `dispose` 自动取消。
- 写进 `build` / `onPageResume` 会让订阅数增长；闭包字面量无法去重。
- 页面里别调 `FlGlobalEventBus.destroy()`（仅测试可用），它会让所有页面的订阅失活。
- 别在异步回调里才订阅：页面销毁后的 `observeEvent` 会被忽略（debug 下断言）。
- 按运行时类型投递：订阅父类型会收到所有子类型，订阅 `Object` 收到全部；`dispatchEvent<T>` 的泛型不参与路由。
- `State` 之外：`FlGlobalEventBus.observeEvent<T>()`（返回 `Stream<T>`，自己 cancel）、`FlGlobalEventBus.dispatchEvent<T>(e)`。
- 回调里再发事件可以；订阅者之间互相触发的环（A 发 B、B 又发 A）超过 64 层会抛 `StateError` 断开，默认的异步总线也一样，别指望靠它做循环。
- 自建总线 `FlEventBus.customController(...)` 只收广播 controller；订阅用 `on<T>()`，别直接听 `controller.stream`（回调里发出的事件在里面是包装过的）。

## 11. 不混入 mixin 的页面（FlPageLifecycleView）

```dart
FlPageLifecycleView(
  onStateChanged: (context, state) {
    if (state == FlLifecycleState.onPageResume) _player.play();
    if (state == FlLifecycleState.onPagePause) _player.pause();
  },
  onRouteParam: (context, routeName, arguments) => Analytics.pageView(routeName),
  child: const Scaffold(),
)
```

- 适用：页面是 `StatelessWidget`、或 `State` 不便再混入。**包在页面的根上**（如上，`child` 是整页的 `Scaffold`）。
- **不要包在列表项、卡片或页面内部的某一小块上**——本库是页面级的，那样拿到的是所在页面的可见性，不是这一块自己的。卡片曝光用 `visibility_detector`；主文件第 2 节有判定办法与该对用户说的话。
- `onPageInit` / `onPageDispose` 时别用回调里的 `context` 查 `InheritedWidget`。Widget 被移出树时补发的 `onPagePause` / `onPageStop` 不在此列（在 `deactivate` 里发出，`context` 可用）。
- 每个实例是一套完整状态机，一个页面放一个即可。

## 12. Controller / ViewModel

`FlPageControllerMixin` 不订阅任何东西，由页面转发：

```dart
class _DetailPageState extends State<DetailPage> with FlPageLifecycleMixin {
  late final _controller = DetailController();

  @override
  void onLifecycleStateChanged(FlLifecycleState state) {
    super.onLifecycleStateChanged(state);                      // 必须
    _controller.onLifecycleChanged(state, context: context);
  }

  @override
  void onPageContextReady(String? routeName, Object? arguments) =>
      _controller.setupRouteInfo(routeName, arguments);
}

class DetailController with FlPageControllerMixin {
  @override
  void onPageResume() => _startPolling();
  @override
  void onPagePause() => _stopPolling();
  @override
  void onPageDispose() => _stopPolling();                      // 它没有 dispose
  @override
  void onPageContextReady(BuildContext? context) {}            // ⚠️ 签名是 BuildContext?
}
```

- `onPageIndexChanged(int, int)` 不经 `onLifecycleChanged` 分发，要页面单独转发。
- Controller 的 `isPageResume` / `isPagePause` 是页面当前状态，只随 resume / pause / stop / dispose 变化；`lifecycleState` 才是「最后一个事件」，转场动画和 App 事件都会覆盖它，别拿它判断页面状态。
- `onPageInit` / `onPageContextReady` 在构建期，Controller 里别改会触发重建的状态。

## 13. 全项目统一埋点

```dart
mixin PageTrackMixin<T extends StatefulWidget> on State<T>, FlPageLifecycleMixin<T> {
  DateTime? _enterAt;

  @override
  void onLifecycleStateChanged(FlLifecycleState state) {
    super.onLifecycleStateChanged(state);    // 必须
    switch (state) {
      case FlLifecycleState.onPageStart:
        _enterAt = DateTime.now();
        Analytics.pageView(_pageId, args: arguments);
      case FlLifecycleState.onPageStop:
        final at = _enterAt;
        if (at != null) Analytics.pageDuration(_pageId, DateTime.now().difference(at));
        _enterAt = null;
      default:
        break;
    }
  }

  // 路由页是 /order，tab 子页是 /home/feed：同一个 getter，不用分两套
  String get _pageId => pagePath ?? '$runtimeType';
}

class _OrderPageState extends State<OrderPage> with FlPageLifecycleMixin, PageTrackMixin {}
```

- 这是唯一正确的叠加形式：叠自己的 mixin，约束在主 mixin 上。
- 页面标识用 `pagePath`（主文件第 6.6 节），路由页与 tab 子页一套代码；子页要按页码驱动可见性时仍需 `observePageIndex => true`，读名字不需要。
- 走统一出口，子类重写 `onPageStart` 不会覆盖埋点。
- 回调里的异常被守卫上报到 `FlutterError.onError`，不会传播；可能失败的操作自己包 `try/catch`。
- 只要「谁切到谁」、不想每个页面都混 mixin，用 §18 的 `FlPageTracker`；只要停留时长，用 §20。

## 14. 回调里 setState 报错

`onPageInit`（`initState`）与 `onPageContextReady`（`didChangeDependencies`）在构建期，`setState` 会抛 `called during build`。这两处只赋值，要刷新就推到帧末：

```dart
WidgetsBinding.instance.addPostFrameCallback((_) { if (mounted) setState(() {}); });
```

`onPagePostFrame` 及之后的回调可以直接 `setState`——包括 Widget 被移出树时补发的 `onPagePause` / `onPageStop`（mixin 兜住了，只赋值不重建）；`onPageDispose` 里的 `setState` 同样不抛但没有意义。仍报这个错（声明式路由在构建期改栈时可能出现）就同样推到帧末。

## 18. 页面切换统一出口（FlPageTracker）

要在**一个地方**拿到全 App 的页面切换时用它；§13 的 mixin 方案要求每个页面都混入，这里页面侧什么都不用做。

```dart
// 在 main() 里、runApp 之前订阅一次；流从不关闭，订阅自己持有、自己 cancel
final sub = FlPageTracker.instance.events.listen((event) {
  Analytics.track('page_change', event.toMap());        // 或读 event.from?.name / event.to?.name
  switch (event) {
    case FlPageRouteChangeEvent():   // 普通页面的 push / pop / remove / replace
      debugPrint('page ${event.action.name} ${event.route.name}');
    case FlPopupRouteChangeEvent():  // dialog / bottom sheet 等弹层的弹出与关闭
      debugPrint('popup ${event.action.name} ${event.route.kind.name}');
    case FlPageIndexChangeEvent():   // PageView / TabBarView / IndexedStack 换页
      debugPrint('${event.from.path} -> ${event.to.path}');
  }
});

// 弹层起名：Flutter 自带的 routeSettings
showDialog<void>(context: context, routeSettings: const RouteSettings(name: 'confirm'), builder: ...);
showModalBottomSheet<void>(context: context, routeSettings: const RouteSettings(name: 'share'), builder: ...);

// 子页起名：names 与 children 一一对应
TabBarView(controller: c, children: FlPageIndexScope.wrapChildren(
  controller: c, names: const ['feed', 'follow', 'mine'], children: pages));
```

- 前提不变：根 `FlRouteObserver()`、每个嵌套栈一个 `FlRouteObserverProxy()`；换页事件要求容器包了 `FlPageIndexScope`（子页**不必**开 `observePageIndex`）。
- 标识与名字：每个事件节点都有 `path`（标识，上报用它）和 `name`（名字 / 别名）。`path` 是路由 path 拼上子页的 path：tab 切换是 `/home/feed` → `/home/trade`；从 `/trade` 子页 push 或弹 dialog / bottom sheet，`from.path` 是 `/home/trade`，返回时 `to.path` 同样。路由的 `name` 取 `RouteSettings.name`，没有再问 `routeNameResolver`，还没有就是 `null`；子页的 `name` 是 `names` 给的别名，没给是 `容器类型_页码`（`isDefaultName` 可用来过滤轮播 banner）。子页的 path 用 `wrapChildren(paths:)` / `wrapItemBuilder(pathBuilder:)` 给，没给时用名字当这一段。页面里的 `pagePath` 是同一个值，且不依赖 `observePageIndex`。完整规则见主文件第 6.6 节。
- `kind`：`page` / `dialog` / `bottomSheet` / `popup` / `overlay`（`opaque: false`）/ `indexedPage`。第三方弹层识别不出时设 `routeKindResolver`。
- 流是**异步**的，回调在微任务里，里面可以 `setState` / 导航；别指望它早于同一次切换的 `onPageStart`。
- 每层容器每次换页只发一条，停稳才发；首次确定页码不发；外层换页不替内层当前页补发，要完整路径读 `path`。
- `to` 为 `null` = 没有页面因此露出来（`pushAndRemoveUntil` 清掉的旧路由、`Navigator.replace` 换的是栈中间）。`popUntil` 是逐个 pop，中间路由各出现一次。
- `isOnScreen` 为 false：外层已切走，或所在路由不是栈顶——**被 dialog 盖住时也是 false**。
- `toMap()` 不含 `arguments` 与路由事件的 `result`（返回值，未必能 JSON 编码），要就自己读字段。事件不携带原始 `Route`。
- 路由名原样进 `toMap()`：深链、Web 上的完整 location 会带 query（`/reset?token=…`），接第三方埋点前在监听回调里去掉（`Uri.tryParse(name)?.path`），带用户 ID 的路径段也要脱敏。`path` 由库拼好，路由段已经去掉了 query / fragment（`/reset?token=abc` 里停在 `/b` → `/reset/b`），但路径里的用户 ID 仍是原样，要和 `name` 一起脱敏。
- 不走 `Navigator` 的弹层（`Scaffold.showBottomSheet`、`OverlayEntry` 弹窗库）收不到，自己并进来：
  `FlPageTracker.instance.emit(FlRouteChangeEvent(action: FlRouteAction.push, route: const FlRouteInfo(kind: FlPageKind.dialog, name: 'x')))`（工厂构造，不能 `const`；按 `kind` 自动成为弹层事件）。
- 只要一类事件用 `on<T>()`：`FlPageRouteChangeEvent` 普通页面、`FlPopupRouteChangeEvent` 弹层、`FlRouteChangeEvent` 全部路由、`FlPageIndexChangeEvent` 换页、`FlPageEvent` 全部切换事件。
- 要**停留时长**用同一个出口的另一族事件 `on<FlPageStayEvent>()`，见 §20；`events` 只报「谁切到谁」。
- 只关心路由 push / pop / replace / remove（含弹层的弹出与关闭）、四种动作的 `from` / `to` 对照表，见 `sc-route.md` §19。
- **订阅写在 `runApp` 之前**：`FlPageTracker` 第一次被用到时才接入页面生命周期，在那之前已经进栈的路由、已经挂载的子页不会被跟踪（没有停留时长、那些子页不发换页事件），debug 下会提示一次。没用过它的 App 没有任何开销。
- 要整体关掉这一族事件：`FlPageTracker.instance.changeEventsEnabled = false`（停留时长是另一个开关，见 §20）。

## 20. 停留时长统一上报（FlPageStayEvent）

要统计**每个页面、弹层、tab 子页各被看了多久**时用它：库已经量好，页面侧什么都不用做，不必像 `sc-page.md` §2 那样每个页面自己记进入时间。

```dart
// 在 main() 里、runApp 之前订阅一次；流从不关闭，订阅自己持有、自己 cancel
final sub = FlPageTracker.instance.on<FlPageStayEvent>().listen((event) {
  Analytics.track('page_stay', event.toMap());   // 或读 event.page.name / event.duration / event.reason
  switch (event) {
    case FlPageRouteStayEvent():    // 普通页面
      debugPrint('page ${event.route.name} ${event.duration.inMilliseconds}ms');
    case FlPopupRouteStayEvent():   // dialog / bottom sheet 等弹层
      debugPrint('popup ${event.route.kind.name} ${event.route.name}');
    case FlPageIndexStayEvent():    // PageView / TabBarView / IndexedStack 的子页
      debugPrint('${event.path} #${event.index}');
  }
});
```

- **在停留结束时发**，一次停留一条：`duration`、`startTime`、`endTime`、`reason`（`FlPageStayEndReason`）。同一个页面被盖住再露出、切走再切回、退后台再回来，各算一次。
- 只要一类用 `on<T>()`：`FlPageRouteStayEvent` 普通页面、`FlPopupRouteStayEvent` 弹层、`FlRouteStayEvent` 全部路由、`FlPageIndexStayEvent` 子页、`FlPageStayEvent` 全部停留；切换与停留一起要用 `on<FlTrackEvent>()`。
- **`events` 里没有停留事件**（它是 `on<FlPageEvent>()`），对 `FlPageEvent` 的 `switch` 不用加分支；对 `FlTrackEvent` / `FlPageStayEvent` 的 `switch` 要把三种停留事件写全。
- 口径与 `onPageStart` / `onPageStop` 一致：
  - dialog、bottom sheet 盖上来，页面的停留**不中断**，弹层自己另算一次；不透明页面盖上来才以 `hidden` 结束。
  - 子页要所在容器与所有外层容器都停在这一页、且宿主路由可见；翻走、外层切走、宿主被盖住都是 `hidden`。
  - 路由被 pop / remove / replace、弹层关闭是 `closed`，其中的子页同样是 `closed`。
  - App 退后台，所有进行中的停留以 `background` 结束，回前台后仍可见的重新开始——**不用自己刨后台时间**。Web 标签页切走、桌面端窗口最小化同样算（比只认 `paused` 的 `onAppBackground` 宽）；来电、下拉通知栏不算。
  - 一帧都没露面的不算：`popUntil` 路过的中间页、`animateTo` 掠过的页、`initialRoute` 生成的下层页——**不用自己加时长阈值过滤**。
- **同一个页面会有多条**：每被盖住、切走、退后台一次就结一次。要「总停留时长」，在监听里按 `event.page.path` 自己累加；只要「用户真的离开了」的那一次，筛 `reason == FlPageStayEndReason.closed`。
- 前提与 §18 相同：根 `FlRouteObserver()`、每个嵌套栈一个 `FlRouteObserverProxy()`（嵌套栈里的页面会跟着所在 tab、宿主路由一起结束）；子页要容器包了 `FlPageIndexScope`（**不必**开 `observePageIndex`）。
- 名字、`kind`、`path`、`toMap()` 不含 `arguments`、路由名要先去 query 再上报，规则都与 §18 相同。`toMap()` 多出 `durationMs`、`startTimeMs`、`reason`。
- 计时出任何异常（含 `routeNameResolver` / `routeKindResolver` 抛异常）只丢那一条停留事件，经 `FlutterError.reportError` 上报，**不影响导航、生命周期回调和其他事件**；不要再在外面包 try/catch。
- **不延长页面的生命周期**：计时器只记着还在栈里的路由和还挂着的子页，路由离栈、子页销毁、`Navigator` 销毁时当场放手，这些收尾路径上出异常也一样（有回归用例盯着）。被问到「开了停留统计会不会内存泄漏」时可以照此回答，不需要宿主做任何清理，订阅自己 `cancel` 即可。
- `duration` 是结束时刻减开始时刻（`endTime - startTime`），取设备的系统时间，不另起计时器；停留期间系统时间被调整会反映到时长里，算出负数时按 0 报。没有订阅者时不构造事件，计时照常。
- App 在前台被杀时，进行中的那一次发不出来（退后台时已经结算过，后台被回收不丢）。要求更严就在 `background` 事件里顺手落盘。
- 不走 `Navigator` 的弹层量不到，自己量好后上报：
  `FlPageTracker.instance.emit(FlRouteStayEvent(route: const FlRouteInfo(kind: FlPageKind.dialog, name: 'x'), duration: elapsed))`（工厂构造，不能 `const`）。
- **开关**：`FlPageTracker.instance.changeEventsEnabled` / `stayEventsEnabled`，默认都开，互相独立，运行中可随时改（跟隐私授权、远程配置走）。关掉的那一族不构造、不发出、不调 resolver，`emit` 手动发的也丢掉；页面生命周期回调不受影响。关着的时候「从哪个子页离开」照样记：关着时被盖住的路由，重新打开后返回，`to.path` 仍是当时离开的那个子页。关停留时进行中的那一次**直接丢弃**不补发，重新打开后此刻可见的页面从那一刻重新计时。别用「取消订阅」代替开关——取消订阅后计时还在跑，别的订阅者也还收得到。只用其中一族时把另一族关掉，可以省掉那一族的事件构造与 resolver 调用（「有没有订阅者」是按整条流算的，不分族）。
- 路由的一次动作里先发切换事件、再发它结束的停留；容器换页不保证两族之间的先后，别依赖。
- 测试里用 `FlPageTracker.instance.debugStayClock = () => fakeNow` 注入时钟，改 `fakeNow` 再触发离开即可断言时长。计时状态挂在全局单例上，`setUp` / `tearDown` 里各调一次 `FlPageTracker.instance.debugResetStays()`（连同时钟与停留开关一起复位）；`changeEventsEnabled` 改过的话自己设回 `true`。
- **某个页面自己**要在离开时用到停留时长做业务（如阅读满 30 秒给奖励），仍在页面里用 `onPageStart` / `onPageStop`（`sc-page.md` §2），别在全局流里按名字匹配。
