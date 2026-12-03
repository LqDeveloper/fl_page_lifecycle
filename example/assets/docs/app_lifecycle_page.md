# FlAppLifecycleMixin

只关心 App 前后台，不需要页面可见性那一套。

## 接入

```dart
class _VideoPageState extends State<VideoPage>
    with FlAppLifecycleMixin {
  @override
  void onAppBackground() => _player.pause();

  @override
  void onAppForeground() => _player.play();
}
```

## 回调

- `onAppForeground` / `onAppBackground`：过滤后的前后台，下拉通知栏、来电这类短暂中断不会触发
- `onAppResume` / `onAppInactive` / `onAppPause`：原始的 `AppLifecycleState`
- `appLifecycleChanged(state)`：全部原始状态，含 `hidden` / `detached`

## 常用状态

- `isForeground`：App 当前是否在前台，任何时候都能读

## 注意

- 进入页面时 App 已在前台，不会补发 `onAppForeground`；要判断当前状态读 `isForeground`。
- 页面里还需要 start / stop 的话，改用 `FlPageLifecycleMixin` 并打开 `observeAppLifecycle`，回调名相同，不要两个叠加。
