# 场景：路由与注册（节号全局唯一，勿改）

## 9. 注册位置

根 `Navigator` 挂 `FlRouteObserver()`，其余每个 `Navigator` 各挂一个**新的** `FlRouteObserverProxy()`。同一实例挂两个会断言 `observer.navigator == null`。不注册不报错。

```dart
MaterialApp(navigatorObservers: [FlRouteObserver()])
GetMaterialApp(navigatorObservers: [FlRouteObserver()])
GoRouter(observers: [FlRouteObserver()])
ShellRoute(observers: [FlRouteObserverProxy()])
StatefulShellBranch(observers: [FlRouteObserverProxy()])                 // 每个分支各一个
appRouter.config(navigatorObservers: () => [FlRouteObserverProxy()])     // auto_route：builder，每次返回新实例
Navigator(key: tabKey, observers: [FlRouteObserverProxy()])              // 手写的 tab 内独立栈
```

## 6. 路由栈批量操作

- **`pushAndRemoveUntil`**：被移除的页面各自 stop；仍被新页盖着的底层页**不会**收到 start。
- **`popUntil`**：被跨过的中间层各闪一对 `start → resume → pause → stop`，埋点用时长阈值过滤。
- **弹窗开着时 `pushReplacement` / `pushAndRemoveUntil`，或直接在弹窗上 `push` 页面**：下层页面只收到过弹窗那次 pause，收不到 stop，`isPageAppeared` 仍为 true；上层 pop 回来时收到 resume（不重复 start）。要精确时长就先 `pop` 弹窗再 `push`。
- **在 `onPageStart` 里同步 `push` 页面**：本页只有 `start → stop`；同步弹窗则 resume 推迟到弹窗关闭。

## 8. 转场动画

```dart
class _DetailPageState extends State<DetailPage> with FlAnimationLifecycleMixin {
  @override
  void onPageEnterAnimationEnd() => _loadHeavyStuff();   // 重活推到转场播完
}
```

（用主 mixin 时这四个回调本来就有，不要叠加。）

- `onPageEnterAnimationStart` 首次进入不保证发：`MaterialApp` / `CupertinoApp` 根 Navigator 上的普通页面会发（早于 PostFrame），dialog、bottom sheet、没包 `HeroControllerScope` 的嵌套 Navigator 里不发。首屏逻辑别依赖它，用 `onPageContextReady`。
- `onPageEnterAnimationEnd` 可能触发两次（iOS 侧滑放弃），须幂等。iOS 侧滑开始拖动时收到的是 `onPageEnterAnimationStart`（不是 leaveStart），松手确定返回时才发 `onPageLeaveAnimationStart`。
- 不可逆操作放 `onPageLeaveAnimationEnd` / `onPageDispose`，不要放 `onPageLeaveAnimationStart`（它只反映动画状态）。
- `home` 页没有转场，两个入场事件都不发。

## 17. tab 内独立路由栈

```dart
PageView(
  controller: _controller,
  children: FlPageIndexScope.wrapChildren(controller: _controller, children: const [TabStack(), TabStack()]),
)

// 一个 tab
Navigator(
  observers: [FlRouteObserverProxy()],
  onGenerateRoute: (s) => MaterialPageRoute<void>(settings: s, builder: (_) => const StackPage()),
)

// 栈内页面
class _StackPageState extends State<StackPage> with FlPageLifecycleMixin {
  @override
  bool get observePageIndex => true;   // 不开就无视外层翻页
}
```

- 栈里页面的 `pageName` 是它自己的路由名，`pagePath` 是外层 tab 的 path 拼上本页路由：`/home/feed/detail`（栈的根路由 `/` 不多拼一段，就是 `/home/feed`）。
- 可见性 =（本栈是当前页）且（本页是本栈栈顶）。划回来只有栈顶页复活，被盖住的下层保持 stopped，等上层 pop 才 start。
- 页面只跟踪自己所在的 `Navigator`：外层路由盖住整个嵌套栈时，内层页面收不到通知。
- 栈内弹窗要 `showDialog(useRootNavigator: false)`，否则弹到根 `Navigator` 上，内层页面收不到 pause。

## 19. 监听路由事件（push / pop / replace / remove，含 dialog、bottom sheet）

要知道「**哪个路由进来了、哪个走了**」时用 `FlPageTracker` 的路由事件。它是全局的、事后的通知，页面侧不用混任何东西；前提只有 §9 的观察者已注册。

```dart
late final StreamSubscription<FlPageRouteChangeEvent> _pageSub;
late final StreamSubscription<FlPopupRouteChangeEvent> _popupSub;

void startRouteTracking() {
  // 普通页面：新页进来、返回上一页、被替换成新页。弹层不会进这里。
  _pageSub = FlPageTracker.instance.on<FlPageRouteChangeEvent>().listen((e) {
    final to = e.to;
    if (to != null) Analytics.pageView(to.name, from: e.from?.name);
  });
  // 弹层：dialog / bottomSheet / popup / overlay 的弹出与关闭。
  _popupSub = FlPageTracker.instance.on<FlPopupRouteChangeEvent>().listen((e) {
    switch (e.action) {
      case FlRouteAction.push:
        Analytics.popupShow(e.route.name, kind: e.route.kind.name);
      case FlRouteAction.pop || FlRouteAction.remove:
        Analytics.popupClose(e.route.name);   // 此时 e.to 是下面那一页，别当成一次新的页面浏览
      case FlRouteAction.replace:
        break;
    }
  });
  // 两种都要：on<FlRouteChangeEvent>()；连 tab 切换一起要：events（见 sc-arch.md §18）
}

void stopRouteTracking() {   // 流从不关闭，订阅自己取消
  _pageSub.cancel();
  _popupSub.cancel();
}
```

**四种动作各自的 `from` / `to`**（`route` 恒为本次变化的主角）

| `action` | 触发 | `route` | `from` | `to` |
|---|---|---|---|---|
| `push` | `push` / `pushNamed` / `showDialog` / `showModalBottomSheet` | 新进来的 | 被盖住的那个（栈里第一个路由时 `null`） | 新进来的 |
| `pop` | `pop` / `maybePop` / 返回键 / 侧滑返回 / 点遮罩关弹层 | 被弹出的 | 被弹出的 | 露出来的那个 |
| `remove` | `removeRoute`、`pushAndRemoveUntil` 清掉的每一个 | 被移除的 | 被移除的 | 露出来的那个；没有页面因此露出则 `null` |
| `replace` | `pushReplacement` / `replace` | **新**换上来的 | 被换掉的 | 新换上来的；换的是栈中间则 `null` |

- **返回值**在 `e.result`：`pop` 是 `Navigator.pop(context, result)` 的参数（dialog、bottom sheet 关闭时带回的值也在这里，如确认框的 `true`），`remove` 是 `removeRoute(route, result)` 的参数，`replace` 是 `pushReplacement(..., result: ...)` 给**被换掉**那个路由（`previousRoute`）的值；`push`、`popUntil` 路过的、没传返回值的都是 `null`。它不进 `toMap()`，上报前自己挑能 JSON 编码的部分。**某个页面自己**要拿下一页的返回值，仍然 `await Navigator.push(...)`，别在全局流里按名字匹配。
- 判断「`to` 是不是真的露出来了」不用自己算：`pop` / `remove` 看 `previousRevealed`，`push` / `replace` 看 `routeOnTop`，不成立时 `to` 已经是 `null`。
- **一次调用可能是多条事件**：`pushReplacement` 只有一条 `replace`（没有单独的 push / remove）；`pushAndRemoveUntil` 是一条 `push` 加若干条 `to == null` 的 `remove`；`popUntil` 是逐个 `pop`，中间路过的路由各当一次 `to`，要过滤就只认最后一条或加时长阈值。
- **弹层**：`route.isPopup` 为 true；细分看 `route.kind`——`dialog`（`showDialog` / `showGeneralDialog` / `showCupertinoDialog`）、`bottomSheet`（`showModalBottomSheet`）、`popup`（`showMenu`、`showCupertinoModalPopup` 等其余 `PopupRoute`）、`overlay`（`opaque: false` 的路由）。
- **名字**是 `RouteSettings.name`：页面来自路由表 / `settings:`，弹层用 `routeSettings: const RouteSettings(name: 'confirm')`。没起名的是 `null`，要统一兜底就在 App 启动时设一次 `FlPageTracker.instance.routeNameResolver = (route) => ...`。
- **从哪个 tab 发起**：`e.from.path` / `e.to.path`，已经是拼好的字符串。点 `/home` 的 `/trade` 子页**里面**的按钮 push 出去（或弹 dialog / bottom sheet），`from.name` 是 `/home`、`from.path` 是 `/home/trade`；点 `/home` 页面自己的按钮，`from.path` 是 `/home`；pop 回来 `to.path` 与离开时一致。按「最近一次按下落在哪」判断，那一页在导航时还得在显示——横滑切 tab 后还没点新页就导航（进 tab 自动弹的窗、定时器、深链），滑走的那页不算，只用路由自己的 path；两样都没给的子页（轮播 banner）不算；刚 push 进来的路由只有自己的 path。子页的 path 用 `wrapChildren(paths:)` 给，没给时用名字当这一段。`toMap()` 里带 `path`。
- 第三方弹层（用 `PageRoute` 实现的底部弹层等）会被认成 `page` / `overlay`，用 `routeKindResolver` 指认；不走 `Navigator` 的弹层（`Scaffold.showBottomSheet`、`OverlayEntry` 弹窗库）根本没有事件，用 `emit` 自己并进来（写法见 sc-arch.md §18）。
- **嵌套 `Navigator`** 的事件也在同一条流里（挂了 `FlRouteObserverProxy` 的那些）。要区分来自哪个栈，读 `e.to.path`：它以外层 tab 的 path 开头，`/home/feed/detail`，与页面里的 `pagePath` 一致（事件不携带原始 `Route`，拿不到 `navigator`）。栈里没起名的路由（栈内弹窗、没设 `settings` 的页面）`path` 为 `null`，不借用外层 tab 的 path；没起名的路由里有子页时也不补子页。要上报就给它起名（弹层用 `routeSettings`）。
- 参数在 `e.route.arguments`；`toMap()` 里**不含**它。事件不携带原始 `Route`。
- 回调是**异步**的（微任务），发生在路由已经变完之后：**拦不住导航**，要拦截返回用 `PopScope`；也别指望它早于页面自己的 `onPageStart`。
- 在 `State` 里订阅要自己在 `dispose` 里 `cancel`，它不像 `FlStateEventBusMixin` 会自动取消。

**别用错工具**

| 需求 | 用 |
|---|---|
| 全局知道路由怎么变（上报、日志、面包屑） | 本节 |
| **某个页面自己**被盖住 / 回来时做事（暂停视频、刷新） | 页面里的 `onPagePause` / `onPageResume` / `onPageStart` / `onPageStop`，别在全局流里按名字匹配 |
| 页面、弹层、tab 子页的停留时长 | `sc-arch.md` §20，`on<FlPageStayEvent>()` |
| 只要一个页面自己的路由事件、不要弹窗区分 | `FlPageRouteMixin`（回调叫 `onRoute*`） |
