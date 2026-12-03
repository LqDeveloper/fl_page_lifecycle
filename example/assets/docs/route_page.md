# FlPageRouteMixin

只关心路由：push / pop / remove / replace 引起的事件，以及转场动画。

## 接入

```dart
class _DetailPageState extends State<DetailPage>
    with FlPageRouteMixin {
  @override
  void onPageContextReady(String? routeName, Object? arguments) {
    _id = (arguments as Map?)?['id'] as String?;
  }

  @override
  void onRouteStart() => _refresh();

  @override
  void onRouteStop() => _pause();
}
```

## 回调

- `onRouteStart` / `onRouteStop`：被普通页面盖住 / 重新露出
- `onRoutePause` / `onRouteResume`：被弹窗盖住 / 弹窗关闭
- `onPageEnterAnimationStart` / `End`、`onPageLeaveAnimationStart` / `End`

## 常用状态

- `routeName` / `arguments` / `modalRoute`
- `isCurrent`：是不是所在 `Navigator` 的栈顶
- `hasRoute`：是否挂到了路由上

## 注意

- 不按页码驱动，也不判断是否真的可见；需要这些请用 `FlPageLifecycleMixin`。
- `onRoutePause` 不做去重，会原样转发。
- 不要和 `FlPageLifecycleMixin` 叠加使用。
