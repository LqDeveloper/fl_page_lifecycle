# FlPageLifecycleView

不混入 mixin，包一层 Widget，用回调拿到同样的事件。适合 `StatelessWidget`，或只想观察页面里的一小块。

## 接入

```dart
FlPageLifecycleView(
  onStateChanged: (context, state) {
    if (state == FlLifecycleState.onPageResume) _player.play();
    if (state == FlLifecycleState.onPagePause) _player.pause();
  },
  onRouteParam: (context, routeName, arguments) {
    Analytics.pageView(routeName);
  },
  child: const DetailBody(),
);
```

## 参数

- `onStateChanged`：18 个生命周期事件都从这里出来
- `onRouteParam`：路由参数就绪
- `onPageIndexChanged`：页码变化，需要 `observePageIndex: true`
- `observePageIndex` / `observeAppLifecycle`：与 mixin 上的同名开关一致
- `child`：原样返回，不多出布局节点

## 注意

- 两个开关必须始终传同一个值。
- 每个实例都是一套完整的生命周期；放在长列表的每一项上要留意数量，App 事件默认关着正是为此。
