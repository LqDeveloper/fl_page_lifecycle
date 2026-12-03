# FlPageTracker

所有页面切换与停留时长的统一出口：路由 push / pop / remove / replace（含 dialog、bottom sheet）、PageView / TabBarView / IndexedStack 的换页，以及它们各自停留了多久，都从一条流出来。页面不需要混入任何东西。

## 接入

```dart
final sub = FlPageTracker.instance.events.listen((event) {
  analytics.track('page_change', event.toMap());
});
```

写在 `main()` 里、`runApp` 之前：`FlPageTracker` 第一次被用到时才接入页面生命周期，在那之前已经进栈的路由、已经挂载的子页不会被跟踪。本示例在 `main()` 里先调了一次 `FlPageTracker()`。

## 只要某一类事件

`on<T>()` 的类型参数选哪一层，就收哪一类：

- `on<FlPageRouteChangeEvent>()`：普通页面的 push / pop / remove / replace，不含弹层
- `on<FlPopupRouteChangeEvent>()`：dialog、bottom sheet 等弹层的弹出与关闭
- `on<FlRouteChangeEvent>()`：上面两种，即全部路由事件
- `on<FlPageIndexChangeEvent>()`：PageView / TabBarView / IndexedStack 换页
- `on<FlPageEvent>()` 或 `events`：全部切换事件

```dart
FlPageTracker.instance.on<FlPageRouteChangeEvent>().listen((e) {
  print('${e.action.name}: ${e.from?.name} → ${e.to?.name}');
});

FlPageTracker.instance.on<FlPopupRouteChangeEvent>().listen((e) {
  if (e.action == FlRouteAction.push) print('弹出 ${e.route.name}');
});

FlPageTracker.instance.on<FlPageIndexChangeEvent>().listen((e) {
  print('${e.from.path} → ${e.to.path}');
});
```

每个事件节点的 `path` 是页面的标识：所在页面的路由 path 拼上子页的 path。本页三个 tab 的 path 是 `/feed`、`/follow`、`/other`，切 tab 时是 `/FlPageTracker/feed → /FlPageTracker/follow`。路由事件只在**从子页里面发起**时才带上子页：切到 follow 后点 tab 里的「从子页里 push」，`from.path` 是 `/FlPageTracker/follow`；点上面「操作」里页面自己的按钮，`from.path` 只是 `/FlPageTracker`。返回时 `to.path` 与离开时一致。上报直接用它：

```dart
FlPageTracker.instance.on<FlPageEvent>().listen((e) {
  print('${e.from?.path} → ${e.to?.path}');
});
```

pop / remove / replace 事件的 `result` 是离开的那个路由带出来的返回值，比如确认框 `Navigator.pop(context, true)` 的 `true`：

```dart
FlPageTracker.instance.on<FlPopupRouteChangeEvent>().listen((e) {
  if (e.action == FlRouteAction.pop) print('${e.route.name} 关闭，返回 ${e.result}');
});
```

`result` 和 `arguments` 一样不进 `toMap()`。

是普通页面还是弹层，看事件的主角 `route`：dialog、bottom sheet、其余弹出菜单和不透明度为 false 的路由算弹层。

本页还有两个用来对照的操作：

- 「3 秒后 push（没有点击的导航）」：模拟定时器、进 tab 自动弹的窗。点完之后 3 秒内横滑切到别的 tab，`from.path` 是 `/FlPageTracker`，不会是滑走的那个 tab；改成点一下新 tab 的内容，`from.path` 就是那个 tab。
- 详情页 `/tracker/detail` 上的「跟踪切换」开关：在这里关着离开、在详情页打开、再返回，返回事件的 `to.path` 仍是离开时的那个 tab。

## 停留时长

页面每「看得见」一段，就在这一段**结束时**发一条停留事件，带 `duration`、`startTime` 和结束原因 `reason`。层级与切换事件对称，同样用 `on<T>()` 选：

- `on<FlPageRouteStayEvent>()`：普通页面
- `on<FlPopupRouteStayEvent>()`：dialog、bottom sheet 等弹层
- `on<FlRouteStayEvent>()`：上面两种
- `on<FlPageIndexStayEvent>()`：PageView / TabBarView / IndexedStack 的子页
- `on<FlPageStayEvent>()`：全部停留事件
- `on<FlTrackEvent>()`：切换与停留一起

```dart
FlPageTracker.instance.on<FlPageStayEvent>().listen((e) {
  analytics.track('page_stay', e.toMap());
});

FlPageTracker.instance.on<FlPopupRouteStayEvent>().listen((e) {
  print('${e.route.name} 停留 ${e.duration.inMilliseconds} ms');
});
```

什么算一次停留：

- 被 dialog、bottom sheet 盖住不算离开，页面的停留不中断；被不透明页面盖住才结束（`hidden`），返回后是新的一次。
- 子页要它所在的容器和所有外层容器都停在这一页，且宿主路由可见。
- App 退后台时所有进行中的停留都结束（`background`），回前台重新开始。Web 标签页切走、桌面端窗口最小化同样算。
- 时长是结束时刻减开始时刻（`endTime - startTime`），取设备的系统时间。
- 路由被 pop / remove / replace 时以 `closed` 结束。
- 没来得及露面的页面（`popUntil` 路过的、`animateTo` 掠过的）不产生停留。

`events` 里只有切换事件，不含停留事件，原有的 `switch` 不用改。

## 开关

两族事件各有一个开关，默认都开，运行中可以随时分别打开和关闭：

```dart
FlPageTracker.instance.changeEventsEnabled = false; // 不要页面切换事件
FlPageTracker.instance.stayEventsEnabled = false;   // 不要停留时长
```

- 关掉的那一族一条都不会出现在流上（`emit` 手动发的也一样），另一族不受影响。
- 关停留时，进行中的那一次直接丢弃，不补发；重新打开后，此刻看得见的页面从这一刻起重新计时。
- 页面自己的生命周期回调（`onPageStart` 等）与这两个开关无关。

## 起名字

弹层用 Flutter 自带的 `routeSettings`：

```dart
showDialog(
  context: context,
  routeSettings: const RouteSettings(name: 'confirm'),
  builder: (_) => const ConfirmDialog(),
);
```

没有名字的路由统一兜底：

```dart
FlPageTracker.instance.routeNameResolver =
    (route) => route is PopupRoute ? 'popup' : null;
```

## 注意

- 流是全局的、从不关闭，订阅由你自己 `cancel`。
- 不经过 `Navigator` 的弹层，用 `FlPageTracker.instance.emit(...)` 手动并进来；它的停留时长自己量好后用 `FlRouteStayEvent(route: ..., duration: ...)` 上报。
- 停留计时出任何异常都只影响那一条事件，不影响导航、生命周期回调和其他事件。
- 前提是 `FlRouteObserver` 已注册，子页已用 `FlPageIndexScope` 包好。
