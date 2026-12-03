# PageView · TabBarView

让 `PageView` / `TabBarView` 的每个子页跟着页码收到 start / stop。

## 接入

用 `FlPageIndexScope.wrapChildren` 包一层子页，页码自动下发：

```dart
PageView(
  controller: _controller,
  children: FlPageIndexScope.wrapChildren(
    controller: _controller,
    children: const [FeedPage(), MinePage()],
  ),
);
```

子页打开 `observePageIndex`：

```dart
class _FeedPageState extends State<FeedPage>
    with FlPageLifecycleMixin {
  @override
  bool get observePageIndex => true;

  @override
  void onPageStart() => _startAutoPlay();

  @override
  void onPageStop() => _stopAutoPlay();
}
```

`PageView.builder` 用 `wrapItemBuilder`，`TabBarView` 传 `TabController` 即可。

## 起名字

```dart
FlPageIndexScope.wrapChildren(
  controller: _tabController,
  names: const ['feed', 'follow', null],
  children: pages,
);
```

没起名的页默认叫 `容器类型_页码`，比如 `TabBarView_2`。

## 注意

- 嵌套时每一层容器都要包 Scope，漏了内层会静默绑到外层上。
- 翻页停稳才提交：`animateToPage(0 → 4)` 掠过的中间页不会收到事件。
- `onPageIndexChanged` 也要打开 `observePageIndex` 才会发出。
- 子页想在划走后保留状态，配合 `AutomaticKeepAliveClientMixin`。
