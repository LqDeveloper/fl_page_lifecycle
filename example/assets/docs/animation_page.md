# FlAnimationLifecycleMixin

只关心路由转场动画，典型用途是把重活推迟到入场动画结束后执行，避免掉帧。

## 接入

```dart
class _GalleryPageState extends State<GalleryPage>
    with FlAnimationLifecycleMixin {
  @override
  void onPageEnterAnimationEnd() => _decodeImages();

  @override
  void onPageLeaveAnimationEnd() => _releaseCache();
}
```

## 回调

- `onPageEnterAnimationStart` / `onPageEnterAnimationEnd`
- `onPageLeaveAnimationStart` / `onPageLeaveAnimationEnd`

## 注意

- iOS 侧滑返回：**开始拖动时收到的是 `onPageEnterAnimationStart`**，不是 leaveStart（手势直接改动画的值，方向沿用入场时的 forward）。拖一半松手弹回，再收到 `onPageEnterAnimationEnd`；拖过去真的返回，松手那一刻才发 `onPageLeaveAnimationStart`，播完发 `onPageLeaveAnimationEnd`。
- 所以 `onPageEnterAnimationEnd` 可能触发两次，放在这里的请求要自己去重。
- 不可逆操作放在 `onPageLeaveAnimationEnd`，不要放在 `onPageLeaveAnimationStart`。
- leaveStart / leaveEnd 发出时本页正在离开、随即销毁，本页的日志面板看不到它们；示例的日志同时打到终端，在那里看。
- 首次进入时 `onPageEnterAnimationStart` 不一定触发，不要依赖它做首屏逻辑。
