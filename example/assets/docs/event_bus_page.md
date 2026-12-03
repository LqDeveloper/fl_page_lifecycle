# FlStateEventBusMixin

在页面里订阅、发布全局事件，订阅随 `dispose` 自动取消。

## 接入

事件就是普通的类：

```dart
class LoginSuccess {
  const LoginSuccess(this.userId);
  final String userId;
}
```

在 `initState` 里订阅，传方法引用：

```dart
class _FeedPageState extends State<FeedPage>
    with FlStateEventBusMixin {
  @override
  void initState() {
    super.initState();
    observeEvent<LoginSuccess>(_onLogin);
  }

  void _onLogin(LoginSuccess event) => _refresh();
}
```

发布：

```dart
dispatchEvent(LoginSuccess(user.id));
```

## State 之外

```dart
final sub = FlGlobalEventBus.observeEvent<LoginSuccess>().listen(_onLogin);
FlGlobalEventBus.dispatchEvent(LoginSuccess(user.id));
```

这种订阅要自己 `cancel`。

## 注意

- 只在 `initState` 里订阅一次；写在 `build` 里会越订越多。
- 传方法引用才能挡住重复订阅，现写的闭包识别不出来。
- 按运行时类型投递：订阅父类型会收到所有子类型。
- 事件全局广播，不可见的页面同样会收到。
