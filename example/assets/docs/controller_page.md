# FlPageControllerMixin

把页面生命周期送进 Controller / ViewModel。它自己不订阅任何东西，事件要由页面转发进来。

## Controller

```dart
class DetailController with FlPageControllerMixin {
  @override
  void onPageResume() => _startPolling();

  @override
  void onPagePause() => _stopPolling();

  @override
  void onPageDispose() => _dispose();
}
```

## 页面转发

两处转发，缺一处 Controller 就收不到对应的东西：

```dart
class _DetailPageState extends State<DetailPage>
    with FlPageLifecycleMixin {
  final _controller = DetailController();

  @override
  void onLifecycleStateChanged(FlLifecycleState state) {
    super.onLifecycleStateChanged(state);
    _controller.onLifecycleChanged(state, context: context);
  }

  @override
  void onPageContextReady(String? routeName, Object? arguments) {
    _controller.setupRouteInfo(routeName, arguments);
  }
}
```

## 常用状态

- `isPageResume` / `isPagePause`：页面当前状态
- `lifecycleState`：最后收到的事件
- `routeName` / `arguments`：由 `setupRouteInfo` 写入
- `isForeground`：App 是否在前台

## 注意

- 页码变化不经 `onLifecycleChanged`，需要页面在 `onPageIndexChanged` 里自己转发。
- Controller 没有 `dispose`，自身资源在 `onPageDispose` 里释放。
