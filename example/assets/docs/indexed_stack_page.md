# IndexedStack

`IndexedStack` 会把所有子页都建出来、只显示一个，换下去的页收不到任何信号。包一层 Scope 就有了 start / stop。

## 接入

用同一个 `ValueNotifier<int>` 同时驱动 `IndexedStack` 和 Scope：

```dart
final _index = ValueNotifier<int>(0);

late final _pages = FlPageIndexScope.wrapChildren(
  controller: _index,
  children: const [HomeTab(), MessageTab(), MineTab()],
);

ValueListenableBuilder<int>(
  valueListenable: _index,
  builder: (context, index, _) =>
      IndexedStack(index: index, children: _pages),
);
```

切页只改这一个值：

```dart
onDestinationSelected: (i) => _index.value = i,
```

子页同样打开 `observePageIndex`：

```dart
@override
bool get observePageIndex => true;
```

## 注意

- 换页当场生效，没有 PageView 那道「等停稳」的延迟。
- 子页不需要 keepAlive：`IndexedStack` 本来就保留所有子页。
- 不开 `observePageIndex` 的话，三个子页会在首帧一起 start，之后再也不 stop。
