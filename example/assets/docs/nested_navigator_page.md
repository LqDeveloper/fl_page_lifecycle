# 多个 Navigator

App 里同时存活多个 `Navigator`（tab 内独立路由栈、go_router 的 `ShellRoute`）时的接法。

## 接入

根 `Navigator` 用 `FlRouteObserver()`，每个嵌套的 `Navigator` 各用一个新的 `FlRouteObserverProxy()`：

```dart
MaterialApp(
  navigatorObservers: [FlRouteObserver()],
  home: const ShellPage(),
);

Navigator(
  observers: [FlRouteObserverProxy()],
  onGenerateRoute: (settings) => MaterialPageRoute(
    builder: (_) => const TabRootPage(),
  ),
);
```

go_router：

```dart
ShellRoute(
  observers: [FlRouteObserverProxy()],
  builder: (context, state, child) => ShellPage(child: child),
  routes: [...],
);
```

## 栈里的页面

栈放在 `PageView` / `IndexedStack` 里时，栈内页面打开 `observePageIndex`，它的可见性 = 本栈是当前 tab 且本页在栈顶：

```dart
@override
bool get observePageIndex => true;
```

## 注意

- 不能把同一个 `FlRouteObserver` 挂到第二个 `Navigator` 上，Flutter 会断言失败。
- proxy 也不能复用，每个 `Navigator` 各 new 一个。
- 栈内弹窗记得 `useRootNavigator: false`，否则弹窗推到根栈上，本页收不到 pause。
