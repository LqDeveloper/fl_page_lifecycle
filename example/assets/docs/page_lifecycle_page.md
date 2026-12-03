# FlPageLifecycleMixin

给 `State` 装上完整的页面生命周期：start / resume / pause / stop，外加首帧、转场动画与 App 前后台。

## 接入

先在 `MaterialApp` 上注册一次观察者：

```dart
MaterialApp(
  navigatorObservers: [FlRouteObserver()],
  home: const HomePage(),
);
```

页面混入 mixin，按需覆写回调：

```dart
class _DetailPageState extends State<DetailPage>
    with FlPageLifecycleMixin {
  @override
  void onPageResume() => _player.play();

  @override
  void onPagePause() => _player.pause();

  @override
  Widget build(BuildContext context) => const Scaffold();
}
```

## 常用回调

- `onPageStart` / `onPageStop`：页面变得可见 / 完全不可见
- `onPageResume` / `onPagePause`：页面可交互 / 失去交互
- `onPageContextReady(routeName, arguments)`：最早能读到路由参数的时机
- `onPagePostFrame`：首帧完成，一定早于首次 `onPageStart`
- `onPageEnterAnimationEnd`：入场动画结束，适合推迟重活
- `onPageDispose`：最后一个事件

## 常用状态

- `isPageAppeared`：现在是否可见
- `isPageResumed`：现在是否可交互
- `routeName` / `arguments` / `pageName`

## 注意

- 弹窗、BottomSheet 盖上来只发 pause，不发 stop：下面的页面仍然可见。
- 判断可见用 `isPageAppeared`，不要用 `isCurrent`：弹窗盖住时 `isCurrent` 已是 false。
- start 之后必有 stop，pause 之后必有 resume 或 stop，重复触发会被挡掉。
- `popUntil` 跨过的中间层会收到一对短暂的 start / stop，这是配对的，不是 bug。
