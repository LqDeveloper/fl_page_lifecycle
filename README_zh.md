# fl_page_lifecycle

给 Flutter 页面装上 Android 风格的生命周期：任意 `State` 上的 `start` / `resume` / `pause` /
`stop`，外加首帧、路由转场动画、App 前后台，以及按页码驱动的容器
（`PageView`、`TabBarView`、`IndexedStack`）。

[![license](https://img.shields.io/badge/license-MIT-blue.svg)](LICENSE)

[English](README.md) | 中文

---

- [为什么需要它](#为什么需要它)
- [核心能力](#核心能力)
- [我该用哪个入口](#我该用哪个入口)
- [与 `visibility_detector` 的区别](#与-visibility_detector-的区别)
- [环境要求](#环境要求)
- [安装](#安装)
- [快速开始](#快速开始)
- [用法](#用法)
- [事件时序](#事件时序)
- [API 速查](#api-速查)
- [第三方依赖](#第三方依赖)
- [注意事项](#注意事项)

## 为什么需要它

Flutter 只给了 `initState` 和 `dispose`，不会告诉你页面什么时候**变得可见**、什么时候
**可以交互**——而视频播放、轮询定时器、曝光埋点、动画，关心的恰恰是这两个时刻。

想自己回答「我这页现在可见吗」，得把 `RouteAware`、`WidgetsBindingObserver`、
`ModalRoute.of(context)!.isCurrent`、`PageController` 监听、首帧回调拼起来，然后把边界情况
一个个做对：

- 弹窗盖上来时页面**仍然可见**，你要的是 `pause` 而不是 `stop`；而 `isCurrent` 这时返回
  `false`，分不出这两种情况。
- `pushAndRemoveUntil` 会对一个**仍被别的路由盖着**的页面发出 `didRemove`。照着直觉写的
  `RouteAware` 会给一个没人看得见的页面发 `start`。
- iOS 侧滑返回一开始拖，路由动画报的是「入场」而不是「退场」；拖到一半放弃，「入场完成」又来一次。
- 页面在 paused 状态下被销毁，你等的那个 `resume` 永远不会来。

这个包把这些账一次算清，给你成对且幂等的回调：**每个 `start` 后面一定有 `stop`，每个
`pause` 后面一定有 `resume` 或 `stop`**，缺的那半边在 `dispose` 时补发。混入一个 mixin，
覆写你关心的回调即可——没有要初始化的东西，也没有要释放的东西。

## 核心能力

- 完整的可见性状态机 —— `onPageStart` / `onPageResume` / `onPagePause` / `onPageStop`，
  成对且幂等；弹窗只 pause 不 stop
- 路由转场动画回调，包含 iOS 侧滑返回中途放弃的情形
- App 前后台，且过滤掉来电、下拉通知栏这类瞬时中断
- `PageView`、`TabBarView`、`IndexedStack` 的子页按页码而非路由驱动
- 通过转发式 observer 支持嵌套 `Navigator`
- 不需要改动现有继承结构 —— [mixin](#1-在-state-上拿到页面生命周期)、
  [包一层 Widget](#4-不混入-mixin包一层-widget)、或[普通 Dart 对象](#5-在-controller--viewmodel-里收事件)
- 页面级全局事件总线，订阅随 `dispose` 自动取消
- [统一的页面切换出口](#7-统一的页面切换出口) —— 路由（含 dialog / bottom sheet）与容器换页汇成一条流，方便统一上报
- [停留时长](#停留时长) —— 页面、弹层、容器子页各被看了多久，同一条流，按类型订阅；切换与停留各有[开关](#开关)
- 只有一个第三方依赖（`meta`），无平台通道，无代码生成

## 我该用哪个入口

| 你想要 | 用 |
|---|---|
| `State` 上的完整生命周期 | [`FlPageLifecycleMixin`](#1-在-state-上拿到页面生命周期) |
| 同上，但页面在 `PageView` / `TabBarView` / `IndexedStack` 里 | [`FlPageIndexScope`](#2-按页码驱动的容器子页) + `observePageIndex` |
| 页面在嵌套 `Navigator` 里 | [`FlRouteObserverProxy`](#3-嵌套-navigator) |
| 不混入 `State` 也要拿到事件 | [`FlPageLifecycleView`](#4-不混入-mixin包一层-widget) |
| 在 Controller / ViewModel 里收事件 | [`FlPageControllerMixin`](#5-在-controller--viewmodel-里收事件) |
| 在一个地方监听全 App 的页面切换（上报） | [`FlPageTracker`](#7-统一的页面切换出口) |
| 统计页面、弹层、tab 子页的停留时长 | [`FlPageTracker.on<FlPageStayEvent>()`](#停留时长) |
| 只要 App 前后台 | `FlAppLifecycleMixin` |
| 只要路由转场动画 | `FlAnimationLifecycleMixin` |
| 只要路由事件，不需要弹窗区分与页码判定 | `FlPageRouteMixin` |

后三个是独立入口。**不要与 `FlPageLifecycleMixin` 叠加使用**——它们订阅同一批事件源，
叠加后每个事件会收到两遍。

## 与 `visibility_detector` 的区别

[`visibility_detector`](https://pub.dev/packages/visibility_detector) 回答的是**几何**问题：
这个 widget 的包围盒有多少落在视口里？本包回答的是**导航**问题：用户现在待的是不是这一页？
两者互不覆盖。

| | `visibility_detector` | `fl_page_lifecycle` |
|---|---|---|
| 观测单位 | 任意 widget，靠唯一 `Key` 标识 | 一个路由页，或按页码驱动的容器子页 |
| 报什么 | `visibleFraction`、`visibleBounds` —— 连续值 | 离散事件：`start` / `resume` / `pause` / `stop` |
| 滚出 `ListView` 视口 | 能检测 —— 这是它的主场 | **不**检测 |
| 被 dialog / bottomSheet 盖住 | 不做遮挡判定 | `pause`，关闭后 `resume` |
| 路由 push / pop | 不覆盖 | 它的主场 |
| App 前后台 | 不覆盖 | 覆盖，且过滤瞬时中断 |
| 接入成本 | 无，包一层 widget 即可 | 需要把 `FlRouteObserver` 注册到 `Navigator` |

**信息流自动播放视频需要两个一起用**：本包告诉你 Feed 页本身是不是 resumed 的——否则你会在
用户已经离开的页面上继续播；`visibility_detector` 告诉你哪张卡片在屏幕上。把两个信号存成两个
字段、在一处合并判断，不要在两个回调里各自调 `play()`。

## 环境要求

| 项 | 要求 |
|---|---|
| Dart SDK | `^3.11.5` |
| Flutter | `>=3.41.9` |
| 平台 | Flutter 支持的全部平台 —— 无插件、无平台通道、不使用 `dart:io` |

平台支持完全继承自你的 Flutter 版本：本包没有任何平台特定实现。

## 安装

```yaml
dependencies:
  fl_page_lifecycle: ^0.0.6
```

```bash
flutter pub get
```

## 快速开始

两步。**漏掉第一步是最高频的问题**——不注册 observer，四个可见性回调就永远不触发，
而且既不报错也没有日志。

```dart
import 'package:flutter/material.dart';
import 'package:fl_page_lifecycle/fl_page_lifecycle.dart';

void main() => runApp(const MyApp());

class MyApp extends StatelessWidget {
  const MyApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      // 第 1 步 —— 注册 observer。嵌套 Navigator 各自还要一个，见下文。
      navigatorObservers: [FlRouteObserver()],
      home: const DetailPage(),
    );
  }
}

class DetailPage extends StatefulWidget {
  const DetailPage({super.key});

  @override
  State<DetailPage> createState() => _DetailPageState();
}

// 第 2 步 —— 混入并覆写你需要的回调。不用初始化，也不用释放。
class _DetailPageState extends State<DetailPage> with FlPageLifecycleMixin {
  @override
  void onPageResume() => debugPrint('visible and interactive');

  @override
  void onPagePause() => debugPrint('covered by a dialog, or leaving');

  @override
  Widget build(BuildContext context) => const Scaffold();
}
```

## 用法

### 1. 在 `State` 上拿到页面生命周期

**什么时候用**：一个路由页，在用户去别处时要停掉某些事情——视频、轮询定时器、动画——
回来时再恢复。

```dart
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:fl_page_lifecycle/fl_page_lifecycle.dart';

class _FeedPageState extends State<FeedPage> with FlPageLifecycleMixin {
  Timer? _poll;
  bool _didLoadHeavy = false;

  // 两个开关默认都是 false，且必须在整个生命周期内保持不变。
  @override
  bool get observeAppLifecycle => true;

  @override
  void onPageContextReady(String? routeName, Object? arguments) {
    // 最早能读到 routeName / arguments 的时机。
    debugPrint('opened $routeName with $arguments');
  }

  @override
  void onPageResume() {
    _poll = Timer.periodic(const Duration(seconds: 5), (_) => _refresh());
  }

  @override
  void onPagePause() {
    _poll?.cancel();
    _poll = null;
  }

  @override
  void onPageEnterAnimationEnd() {
    if (_didLoadHeavy) return; // 可能触发两次，见「注意」
    _didLoadHeavy = true;
    _decodeLargeImages();
  }

  @override
  void onAppForeground() => _refresh(); // 真的从后台回来，不是拉了下通知栏

  @override
  void onPageDispose() => _poll?.cancel();

  void _refresh() {}
  void _decodeLargeImages() {}

  @override
  Widget build(BuildContext context) => const Scaffold();
}
```

**两个开关**

| 名称 | 类型 | 默认值 | 说明 |
|---|---|---|---|
| `observePageIndex` | `bool` | `false` | 按页码而非路由驱动可见性，要求外层有 `FlPageIndexScope` |
| `observeAppLifecycle` | `bool` | `false` | 订阅 App 前后台。每个实例多两条全局流订阅 |

**随时可读的状态**

`isPageAppeared`、`isPageResumed`、`isForeground`、`routeName`、`arguments`、`isCurrent`、
`isInPageScope`、`pageIndex`、`currentPageIndex`、`pageScopeDepth`。

**注意**

- 判断「页面可见吗」用 `isPageAppeared`，**不要**用 `isCurrent`——弹窗盖上来时它是 `false`，
  而页面其实完整地显示着。
- 两个开关会被提前读取，必须是编译期常量。写成 `widget.something` 会在 debug 下触发断言。
- `onPageEnterAnimationEnd` 可能触发两次：iOS 侧滑返回开始拖动时动画由 `completed` 变成
  `forward`（这时收到的是 `onPageEnterAnimationStart`，不是 leaveStart），中途放弃又回到
  `completed`。放在那里的副作用操作必须自己做幂等。

### 2. 按页码驱动的容器子页

**什么时候用**：`PageView`、`TabBarView`、`IndexedStack` 的子页。它们划出视口后依然活着，
因此没有任何信号告诉它们「我被换下去了」——`dispose` 不走，路由也没变。

在容器一侧把子页包一层即可，页码会自动下发。

```dart
import 'package:flutter/material.dart';
import 'package:fl_page_lifecycle/fl_page_lifecycle.dart';

class _TabsPageState extends State<TabsPage> {
  final _controller = PageController();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return PageView(
      controller: _controller,
      children: FlPageIndexScope.wrapChildren(
        controller: _controller,
        children: const [HomeTab(), FeedTab(), MineTab()],
      ),
    );
  }
}

class _FeedTabState extends State<FeedTab> with FlPageLifecycleMixin {
  // 不开这个开关，子页会被当成普通页面：首帧就 start，之后再也不 stop。
  @override
  bool get observePageIndex => true;

  @override
  void onPageStart() => debugPrint('this tab is now the current page');

  @override
  void onPageStop() => debugPrint('swiped away');

  @override
  void onPageIndexChanged(int from, int to) => debugPrint('$from -> $to');

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}
```

`IndexedStack` 没有控制器，把驱动它 `index` 的那个 `ValueListenable<int>` 传进来即可——
两边读的是同一个对象，不可能对不上：

```dart
final _index = ValueNotifier<int>(0);
late final _pages = FlPageIndexScope.wrapChildren(
  controller: _index,
  children: const [HomeTab(), FeedTab(), MineTab()],
);

void onTap(int i) => _index.value = i;

@override
Widget build(BuildContext context) => ValueListenableBuilder<int>(
  valueListenable: _index,
  builder: (context, index, _) => IndexedStack(index: index, children: _pages),
);
```

**`FlPageIndexScope` 的静态方法**

| 名称 | 签名 | 说明 |
|---|---|---|
| `wrapChildren` | `({required Listenable controller, required List<Widget> children}) → List<Widget>` | 逐个包装子列表，下标即页码 |
| `wrapItemBuilder` | `({required Listenable controller, required NullableIndexedWidgetBuilder builder}) → NullableIndexedWidgetBuilder` | 包装 `PageView.builder` 的 `itemBuilder` |
| `depthOf` | `(BuildContext) → int` | Scope 嵌套深度，最外层 `0`，不在 Scope 中为 `-1` |

**注意**

- `controller` 接受 `PageController`、`TabController` 或 `ValueListenable<int>`，
  其他类型在 debug 下触发断言。
- **滚动型容器只在停稳时提交可见性。** `animateToPage(0 → 4)` 会从中间几页掠过去，
  但它们一个事件都不会发——否则曝光埋点会凭空多出三次页面浏览。`jumpToPage` 不产生滚动活动，
  当场提交；`IndexedStack` 没有中间态，同样当场提交。
- **嵌套时每一层都要包。** 只包外层不会报错：内层子页会静默绑到外层的 Scope 上，
  切内层子页时永远不 stop。debug 下会提示一次。

### 3. 嵌套 `Navigator`

**什么时候用**：go_router 的 `ShellRoute` / `StatefulShellRoute`、auto_route 的嵌套 router、
或手写的 tab 内独立栈——任何同时存在多个 `Navigator` 的结构。

`FlRouteObserver` 是单例，而 Flutter 的 `Navigator` 会断言一个 observer 实例最多只绑定一个
`NavigatorState`。所以根 `Navigator` 用单例，其余每个嵌套 `Navigator` 各用一个 proxy，
它们转发到同一张订阅表：

```dart
import 'package:flutter/material.dart';
import 'package:fl_page_lifecycle/fl_page_lifecycle.dart';

class TabStack extends StatelessWidget {
  const TabStack({super.key, required this.builder});

  final WidgetBuilder builder;

  @override
  Widget build(BuildContext context) {
    return Navigator(
      // 每个 Navigator 一个新 proxy。复用同一个会触发同样的断言。
      observers: [FlRouteObserverProxy()],
      onGenerateRoute: (settings) =>
          MaterialPageRoute<void>(settings: settings, builder: builder),
    );
  }
}
```

go_router 也是同一个形状——根用 `GoRouter(observers: [FlRouteObserver()])`，
每个 shell 用 `ShellRoute(observers: [FlRouteObserverProxy()])`。

**注意**

- 页面只跟踪**自己所在**的那个 `Navigator`。外层路由把整个嵌套 `Navigator` 盖住时，
  内层页面不会收到通知。需要这种联动的话，在嵌套 `Navigator` 外面包一层
  `FlPageLifecycleView` 往下转发。
- `showDialog` 默认 `useRootNavigator: true`。想让嵌套栈里的页面收到 `onPagePause`，
  要显式传 `false`。

### 4. 不混入 mixin，包一层 Widget

**什么时候用**：页面是 `StatelessWidget`、`State` 上已经不方便再加 mixin、
或者你只想观测某一块子树。

```dart
import 'package:flutter/material.dart';
import 'package:fl_page_lifecycle/fl_page_lifecycle.dart';

class DetailPage extends StatelessWidget {
  const DetailPage({super.key});

  @override
  Widget build(BuildContext context) {
    return FlPageLifecycleView(
      onStateChanged: (context, state) {
        if (state == FlLifecycleState.onPageResume) debugPrint('resumed');
      },
      onRouteParam: (context, routeName, arguments) => debugPrint('$routeName'),
      child: const Scaffold(),
    );
  }
}
```

**参数**

| 参数 | 类型 | 默认值 | 说明 |
|---|---|---|---|
| `observePageIndex` | `bool` | `false` | 与 mixin 上同名开关含义一致 |
| `observeAppLifecycle` | `bool` | `false` | 与 mixin 上同名开关含义一致 |
| `onStateChanged` | `FlPageLifecycleCallback?` | `null` | 每一个 `FlLifecycleState` 事件 |
| `onRouteParam` | `FlPageRouteParamCallback?` | `null` | 路由名与参数就绪时回调 |
| `onPageIndexChanged` | `FlPageIndexChangedCallback?` | `null` | 页码变化，`(from, to)`；需要 `observePageIndex: true` |
| `child` | `Widget` | 必填 | 原样返回，不引入布局节点 |

**注意**

- 不要在 `onPageInit` / `onPageDispose` 时机用回调里的 `context` 查 `InheritedWidget`：
  此时 `State` 还没挂上，或正在 unmount。Widget 被移出树时补发的 `onPagePause` /
  `onPageStop` 不在此列——它们在 `deactivate` 里发出，`context` 照常可用。
- 每个实例都是一套完整的状态机。一个页面放几个是免费的，列表里放几百个就不是——
  尤其是同时打开 `observeAppLifecycle: true`（每个实例两条全局订阅）。

### 5. 在 Controller / ViewModel 里收事件

**什么时候用**：启停逻辑写在 widget 树之外。

`FlPageControllerMixin` **不订阅任何东西**——事件必须由页面转发进来。

```dart
import 'package:flutter/material.dart';
import 'package:fl_page_lifecycle/fl_page_lifecycle.dart';

class DetailController with FlPageControllerMixin {
  @override
  void onPageResume() => debugPrint('start polling');

  @override
  void onPagePause() => debugPrint('stop polling');

  // 注意签名是 BuildContext?，不是 (String?, Object?)。
  @override
  void onPageContextReady(BuildContext? context) => debugPrint('$routeName');
}

class _DetailPageState extends State<DetailPage> with FlPageLifecycleMixin {
  final _controller = DetailController();

  @override
  void onLifecycleStateChanged(FlLifecycleState state) {
    super.onLifecycleStateChanged(state); // 必须调用
    _controller.onLifecycleChanged(state, context: context);
  }

  @override
  void onPageContextReady(String? routeName, Object? arguments) {
    _controller.setupRouteInfo(routeName, arguments);
  }

  @override
  Widget build(BuildContext context) => const Scaffold();
}
```

**注意**

- 必须转发两处（`onLifecycleChanged` 与 `setupRouteInfo`）；页码变化还要第三处，
  因为它不属于 `FlLifecycleState`。
- 这个 mixin 不持有任何订阅，因此没有 `dispose`——自己的资源在 `onPageDispose` 里释放。

### 6. 页面级全局事件

**什么时候用**：一个页面要对另一个页面发生的事情做出反应——登录成功、购物车更新——
又不想把 stream 一层层传下去。

```dart
import 'package:flutter/material.dart';
import 'package:fl_page_lifecycle/fl_page_lifecycle.dart';

class LoginSuccess {
  const LoginSuccess(this.userId);
  final String userId;
}

class _HeaderState extends State<Header> with FlStateEventBusMixin {
  @override
  void initState() {
    super.initState();
    // 传方法引用，不要写闭包字面量，理由见「注意」。
    observeEvent<LoginSuccess>(_onLogin);
  }

  void _onLogin(LoginSuccess event) => setState(() {});

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}

// 在别处：
void publish() => FlGlobalEventBus.dispatchEvent(const LoginSuccess('u1'));
```

**注意**

- `observeEvent` 只在 `initState` 里调**一次**。写进 `build` 会让订阅数随每次重建增长。
  mixin 会挡掉重复的 `(类型, 回调)` 组合并在 debug 下断言，但只有**方法引用**认得出来，
  每次现写的闭包字面量识别不了。
- 页面销毁之后再调 `observeEvent`（常见于异步回调里才订阅）会被忽略，debug 下断言报错；
  否则这条订阅再也不会被取消，全局总线会一直留住这个页面。
- 按事件的**运行时类型**投递：订阅父类型会收到所有子类型，订阅 `Object` 会收到全部事件；
  `dispatchEvent<T>` 的泛型参数不参与路由。
- `FlGlobalEventBus.destroy()` 是进程级操作，标了 `@visibleForTesting`，只用于测试 tearDown；
  在 `State.dispose` 里调用会让其他所有存活订阅静默失效。mixin 已经在 `dispose` 里取消了自己那几条。
- 同步总线（`FlEventBus(sync: true)`）里，回调中再发事件是允许的：新事件排到当前事件派发完之后。
- 订阅者之间互相触发形成的环（A 的回调发 B，B 的回调又发 A）会在 64 层处被截断，抛
  `StateError`，不会卡死界面。默认的异步总线和同步总线都一样。
- `FlEventBus.customController` 只接受广播 controller，否则构造时抛 `ArgumentError`。

### 7. 统一的页面切换出口

**什么时候用**：要在一个地方拿到全 App 的页面切换——路由 push / pop / remove / replace
（含 dialog、bottom sheet），以及 `PageView` / `TabBarView` / `IndexedStack` 的换页——
用来做统一的页面上报，而不想在每个页面里各写一遍。

```dart
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:fl_page_lifecycle/fl_page_lifecycle.dart';

late final StreamSubscription<FlPageEvent> subscription;

void setUpPageTracking() {
  subscription = FlPageTracker.instance.events.listen((event) {
    // 只做统一上报：from / to 两端各有 name 与 kind。
    debugPrint('${event.from?.name} -> ${event.to?.name}');

    // 需要细节再按子类型匹配。
    switch (event) {
      case FlPageRouteChangeEvent():
        debugPrint('页面 ${event.action.name} ${event.route.name}');
      case FlPopupRouteChangeEvent():
        debugPrint('弹层 ${event.action.name} ${event.route.kind.name}');
      case FlPageIndexChangeEvent():
        debugPrint('${event.from.path} -> ${event.to.path}');
    }
  });
}

// 弹层的名字用 Flutter 自带的 routeSettings 起。
void showConfirm(BuildContext context) {
  showDialog<void>(
    context: context,
    routeSettings: const RouteSettings(name: 'confirm_delete'),
    builder: (_) => const AlertDialog(title: Text('Delete?')),
  );
}

// 子页的 path（标识）与名字（别名）交给 Scope，都与 children 一一对应，都可选。
Widget buildTabs(TabController controller) => TabBarView(
  controller: controller,
  children: FlPageIndexScope.wrapChildren(
    controller: controller,
    paths: const ['/feed', '/follow', '/mine'],
    names: const ['推荐', '关注', '我的'],
    children: const [Text('feed'), Text('follow'), Text('mine')],
  ),
);
```

页面侧**不需要做任何事**：注册了 `FlRouteObserver` 就有路由事件，用 `FlPageIndexScope`
包了子页就有换页事件，不要求混入任何 mixin。

**在 `runApp` 之前用一次 `FlPageTracker`**（开始监听、设 resolver 都算）。它第一次被用到时才
接入页面生命周期：在那之前已经进栈的路由、已经挂载的子页不会被跟踪——没有停留时长，那些子页
的换页事件也不发（之后进栈的路由、新挂载的子页不受影响）。debug 下接入晚了会在控制台提示
一次。反过来，从没用过 `FlPageTracker` 的 App 不会为它付出任何开销。

**只要某一类事件**：`on<T>()` 的类型参数选哪一层，就收哪一类。

| 订阅 | 收到 |
|---|---|
| `on<FlPageRouteChangeEvent>()` | 普通页面的 push / pop / remove / replace，不含弹层 |
| `on<FlPopupRouteChangeEvent>()` | dialog、bottom sheet 等弹层的弹出与关闭 |
| `on<FlRouteChangeEvent>()` | 上面两种，即全部路由事件 |
| `on<FlPageIndexChangeEvent>()` | `PageView` / `TabBarView` / `IndexedStack` 换页 |
| `on<FlPageEvent>()` 或 `events` | 全部切换事件（不含[停留事件](#停留时长)） |

是普通页面还是弹层，看事件的主角 `route`：dialog、bottom sheet、其余 `PopupRoute` 与
`opaque: false` 的路由算弹层（`route.isPopup`），其余算普通页面。

```dart
FlPageTracker.instance.on<FlPopupRouteChangeEvent>().listen((e) {
  if (e.action == FlRouteAction.push) debugPrint('弹出 ${e.route.name}');
});
```

| 事件 | 字段 |
|---|---|
| `FlRouteChangeEvent`（及两个子类） | `action`（`push` / `pop` / `remove` / `replace`）、`route`、`previousRoute`、`previousRevealed`、`routeOnTop`、`isPopup`、`result` |
| `FlPageIndexChangeEvent` | `fromIndex` / `toIndex`、`fromName` / `toName`、`depth`、`path`、`route`、`isOnScreen` |

两者都有 `from` / `to`（各带 `path`、`name` 与 `kind`）和 `toMap()`。**`path` 是页面的标识，上报用它**；
`name` 只是名字 / 别名。`kind` 取值：`page`、`dialog`、
`bottomSheet`、`popup`（其余 `PopupRoute`）、`overlay`（`opaque: false` 的路由）、
`indexedPage`（容器子页）。

**名字从哪来**

| 对象 | 名字 | 没给时 |
|---|---|---|
| 路由、dialog、bottom sheet | `RouteSettings.name` | `FlPageTracker.instance.routeNameResolver` 的返回值，再没有就是 `null` |
| 容器子页 | `wrapChildren(names:)` / `wrapItemBuilder(nameBuilder:)` / `FlPageIndexScope(pageName:)` | `容器类型_页码`，如 `TabBarView_1` |

默认名字里的容器类型按控制器推断：`PageController` → `PageView`，`TabController` →
`TabBarView`，`ValueListenable<int>` → `IndexedStack`；用 `containerName` 可以改掉。

**所有页面用同一个 path 模型。** `path` 是所在页面的路由 path 拼上子页的 path，嵌套时一路拼下去。
路由页、子页、事件里的 `from` / `to` 都按这一条规则取值。

| 页面 | `name` | `path` |
|---|---|---|
| 路由页 `/home` | `/home` | `/home` |
| `/home` 里 path 为 `/trade`、别名「交易」的 tab | `交易` | `/home/trade` |
| `/trade` 里再嵌套的 `/spot` | 它的别名 | `/home/trade/spot` |
| tab `/feed` 内独立路由栈里的 `/detail` | `/detail` | `/home/feed/detail` |

子页的 path 用 `wrapChildren(paths:)` / `wrapItemBuilder(pathBuilder:)` / `FlPageIndexScope(path:)` 给，**可选**。
没给时用这一页的名字当这一段（没起名就是默认名字）：`/home/feed`、`/home/TabBarView_1`。拼接时中间
恰好一个 `/`：开头写不写 `/` 都行，根路由 `/` 拼 `/trade` 得到 `/trade`。

| 发生了什么（home 页是 `/home`） | `from.path` | `to.path` |
|---|---|---|
| tab 从 `/feed` 切到 `/trade` | `/home/feed` | `/home/trade` |
| 点 `/trade` 子页里的按钮 push `/detail`，或弹 dialog、bottom sheet | `/home/trade` | `/detail`（弹层是它的名字） |
| 点 `/home` 页面自己（子页外面）的按钮 push `/detail` | `/home` | `/detail` |
| 从 `/detail` 返回 | `/detail` | 与离开时的 `from` 相同：`/home/trade` 或 `/home` |

```dart
FlPageTracker.instance.on<FlPageEvent>().listen((e) {
  Analytics.pageView(e.to?.path, from: e.from?.path);
});
```

- 路由事件里 `from.name` / `to.name` 仍是 `RouteSettings.name`（`/home`），只有 `path` 带上了子页。
  补的是**发起这次导航的子页**，按「最近一次按下落在哪」判断：落在某个给了 path 或名字、并且
  **导航那一刻仍在显示**的子页里（嵌套时取最深的那一层），就补它；按在页面自己的按钮上，只用路由
  自己的 path。没有点击的导航（进 tab 自动弹的窗、定时器、深链）同样按最近那次按下算，所以横滑切
  tab 之后、还没点新页就导航，滑走的那一页不算，只用路由自己的 path。
- 返回时（pop / remove 后露出来的那一端），`to.path` 用这个路由上次离开时记下的 path，与当时的
  `from.path` 一致。
- path 和名字都没给的子页（轮播 banner 这类只包了 Scope 的）不进路由事件的 `path`。
- 刚 push 进来的路由还没构建出子页，它的 `path` 就是路由自己的。
- 路由没有名字时，路由事件里它的 `path` 为 `null`：tab 内独立路由栈里的也一样，不借用外层 tab
  的 path（否则栈内没起名的弹窗会和栈的根页面同一个 path）；里面有子页也不补（否则只剩一个裸的
  子 path，如 `/a`，和真正叫 `/a` 的路由分不出来）。给页面、弹层起名用 `RouteSettings` /
  `routeSettings`。这类路由里子页自己的 `path`（换页事件、`pagePath`）不带路由段，就是 `/a`。
- 路由名带 query / fragment 时（深链、Web 上的完整 location），`path` 里的路由段会去掉它们：
  `/reset?token=abc` 里停在 `/b` 子页，`path` 是 `/reset/b`。`name` 仍是原样。
- 只有路由**切换**事件补子页。停留事件里的路由只到路由自己为止——那段停留可能跨过了好几个 tab；
  子页各自的停留看 `FlPageIndexStayEvent`，它的 `path` 是 `/home/trade`。
- 没构建过的子页也拿得到 path 和名字（`jumpToPage`、不带动画切 tab）：`wrapChildren` /
  `wrapItemBuilder` 给的是整层的表。直接写 `FlPageIndexScope(path: ...)` 的要等那一页挂载后才查得到。

页面里用 `FlPageLifecycleMixin.pagePath` / `pageName` 读同样的值，**与 `observePageIndex` 无关**——
那个开关只决定可见性要不要跟着页码走。

**注意**

- 流是**异步**的，监听回调在微任务里执行，不会落在 `Navigator` 整理路由栈或 `build` 期间。
- 流从不关闭，订阅由你自己持有的 `StreamSubscription` 取消。没有订阅者时不构造任何事件对象。
- 每层容器每次换页只发一条；滚动型容器沿用「停稳才提交」，`animateToPage(0 → 4)`
  只有一条 0 → 4。首次确定页码不算换页，不发。
- 不在屏幕上的容器换页（外层已切走、或所在路由被盖住）照常发，用 `isOnScreen` 区分。
  注意被 dialog 盖住时 `isOnScreen` 也是 `false`。
- `pop` / `remove` 之后下层没有真的露出来时（`pushAndRemoveUntil` 清掉的旧路由），
  `to` 为 `null`、`previousRevealed` 为 `false`。
- 外层容器换页**不会**替内层当前子页补发事件。
- `result` 是离开的那个路由带出来的返回值：pop 是 `Navigator.pop(context, result)` 的参数（dialog、
  bottom sheet 关闭时带回的值也在这里），remove 是 `removeRoute(route, result)` 的参数，replace 是
  `pushReplacement(..., result: ...)` 给**被换掉**那个路由的值；push 与没传返回值时为 `null`。
- `toMap()` 不含路由的 `arguments` 和 `result`（它们可以是任意对象，未必能 JSON 编码），需要时自己读字段。
- 事件只携带名字、类别与参数，不携带原始 `Route`：监听者拿不到 `navigator`，缓存事件也不会留住已经离开的页面。
- 本库自身不采集、不存储、不外传任何数据。路由名与 `arguments` 原样交给你的监听者，
  其中可能带用户标识（如 `/user/123`）；深链、Web 上的完整 location 还可能带 query
  （如 `/reset?token=…`）。`toMap()` 对路由名不做任何处理，上报前请在监听回调里去掉 query、
  脱敏标识，例如 `Uri.tryParse(name)?.path`。`path` 由库拼好，路由段已经去掉了 query / fragment，
  但路径里的用户标识（如 `/user/123`）仍是原样，要和 `name` 一起脱敏。
- 不走 `Navigator` 的弹层（`Scaffold.showBottomSheet`、基于 `OverlayEntry` 的弹窗库）
  收不到，用 `FlPageTracker.instance.emit(...)` 自己并进同一条流。
- 第三方路由类型识别不出 `kind` 时，用 `FlPageTracker.instance.routeKindResolver` 指认。

#### 停留时长

**什么时候用**：要统计每个页面、弹层、tab 子页各被看了多久，而不想在每个页面里自己记
开始时间、自己处理被盖住和退后台。

页面每「看得见」一段，就在这一段**结束时**发一条停留事件。页面侧同样不需要做任何事，
订阅的还是同一个 `FlPageTracker`：

```dart
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:fl_page_lifecycle/fl_page_lifecycle.dart';

late final StreamSubscription<FlPageStayEvent> staySubscription;

void setUpStayTracking() {
  staySubscription = FlPageTracker.instance.on<FlPageStayEvent>().listen((event) {
    // 统一上报：谁（page）、看了多久（duration）、为什么结束（reason）。
    debugPrint(
      '${event.page.name} ${event.duration.inMilliseconds}ms ${event.reason.name}',
    );

    // 需要细节再按子类型匹配。
    switch (event) {
      case FlPageRouteStayEvent():
        debugPrint('页面 ${event.route.name}');
      case FlPopupRouteStayEvent():
        debugPrint('弹层 ${event.route.kind.name} ${event.route.name}');
      case FlPageIndexStayEvent():
        debugPrint('子页 ${event.path} 第 ${event.index} 页');
    }
  });
}
```

事件的层级与切换事件对称，同样用 `on<T>()` 选：

| 订阅 | 收到 |
|---|---|
| `on<FlPageRouteStayEvent>()` | 普通页面的停留 |
| `on<FlPopupRouteStayEvent>()` | dialog、bottom sheet 等弹层的停留 |
| `on<FlRouteStayEvent>()` | 上面两种，即全部路由的停留 |
| `on<FlPageIndexStayEvent>()` | `PageView` / `TabBarView` / `IndexedStack` 子页的停留 |
| `on<FlPageStayEvent>()` | 全部停留事件 |
| `on<FlTrackEvent>()` | 切换事件与停留事件一起 |

| 事件 | 字段 |
|---|---|
| 所有停留事件 | `page`（带 `name` 与 `kind`）、`duration`、`startTime`、`endTime`、`reason`、`toMap()` |
| `FlRouteStayEvent`（及两个子类） | `route`、`isPopup` |
| `FlPageIndexStayEvent` | `index`、`name`、`depth`、`path`、`route` |

**什么算一次停留**。口径与 `onPageStart` / `onPageStop` 一致：

| 发生了什么 | 结果 |
|---|---|
| 上面盖了 dialog、bottom sheet | 页面的停留**不中断**；弹层自己另算一次停留 |
| 被不透明的普通页面盖住 | 以 `hidden` 结束；返回后露出来是**新的一次** |
| 容器翻到别的页、外层容器切走、宿主路由被盖住 | 子页以 `hidden` 结束 |
| 路由被 pop / remove / replace，弹层关闭 | 以 `closed` 结束，其中的子页也一样 |
| App 退到后台（移动端切走、Web 标签页切走、桌面端窗口最小化） | 所有进行中的停留以 `background` 结束；回前台后仍可见的重新开始。来电、下拉通知栏不算 |
| 一帧都没露面（`popUntil` 路过的页、`animateTo` 掠过的页、`initialRoute` 生成的下层页） | 不产生停留 |

**注意**

- 停留事件**不在** `events` 里（它只有切换事件），已有的 `switch (event)` 不用改；
  要两类一起收用 `on<FlTrackEvent>()`。路由的一次动作里先发切换事件，再发它结束的那些停留；
  容器换页不保证两者的先后（不保活的子页可能先被容器回收），不要依赖。
- **异常不外溢**：计时里任何一步出错（包括 `routeNameResolver` / `routeKindResolver`
  抛异常）都只丢那一条停留事件，经 `FlutterError.reportError` 上报，不影响导航、
  页面生命周期回调和其他事件。
- `duration` 是结束时刻减开始时刻（`endTime - startTime`），两个时刻都取自设备的系统时间，
  不另起计时器。停留期间系统时间被调整会原样反映到时长里，被往回调算出负数时按 0 报。
- 没有订阅者时不构造事件，但计时照常进行，中途订阅拿到的时长仍然是完整的。
- 停留在结束时才发：App 在前台被杀掉时，进行中的那一次不会发出。退后台时已经以
  `background` 结束，所以后台被回收不丢数据。
- 嵌套 `Navigator` 里的页面跟着外层走：所在 tab 被切走、宿主路由被盖住时一并结束。
  前提同样是内层注册了 `FlRouteObserverProxy`。
- 不走 `Navigator` 的弹层量不到，自己量好后上报：
  `FlPageTracker.instance.emit(FlRouteStayEvent(route: FlRouteInfo(kind: FlPageKind.dialog, name: 'toast'), duration: elapsed))`。
- 测试里用 `FlPageTracker.instance.debugStayClock` 注入时钟，不必真的等。

#### 开关

两族事件各有一个开关，默认都开，运行中可以随时分别打开和关闭（例如跟着用户的隐私授权
或远程配置走）：

```dart
FlPageTracker.instance.changeEventsEnabled = false; // 不要页面切换事件
FlPageTracker.instance.stayEventsEnabled = false;   // 不要停留时长
```

| 开关 | 管的事件 | 关掉之后 |
|---|---|---|
| `changeEventsEnabled` | `FlPageEvent` 一族：路由 push / pop / remove / replace（含弹层）与容器换页 | 不再构造、不再发出；关着时发生的切换不会在重新打开后补发 |
| `stayEventsEnabled` | `FlPageStayEvent` 一族：页面、弹层、容器子页的停留 | 不再计时；进行中的那一次**直接丢弃**，不补发事件 |

- 两个开关互相独立：关掉一族，另一族照常。
- 重新打开停留开关时，此刻看得见的页面从这一刻起算一次新的停留，关着的那段时间不计入。
- 关掉的那一族连 `routeNameResolver` / `routeKindResolver` 都不会调；经 `emit(...)`
  手动发进来的事件同样被丢掉。
- 页面生命周期回调（`onPageStart` 等）与这两个开关**无关**，照常触发。

## 事件时序

`FlLifecycleState` 共 18 个值，它的 dartdoc 是权威的时序契约。常见序列：

```
push 进入页面    onPageInit → onPageContextReady → onPagePostFrame
                 → onPageStart → onPageResume → onPageEnterAnimationEnd

被页面覆盖       onPagePause → onPageStop   ...返回...   onPageStart → onPageResume
被弹窗覆盖       onPagePause               ...关闭...    onPageResume
自身 pop         onPageLeaveAnimationStart → onPagePause → onPageStop
                 → onPageLeaveAnimationEnd → onPageDispose
```

状态机替你保证的四件事：

- **成对** —— `start` 之后一定有 `stop`；缺的那半边在 `dispose` 时补发。
- **幂等** —— 重复触发被挡掉，不会连着来两个 `start`。
- **有序** —— `onPagePostFrame` 一定早于首帧的 `onPageStart`，所以那里量到的尺寸在
  `start` 里可以直接用。
- **弹窗只 pause 不 stop** —— 此刻页面还在屏幕上。「弹窗」指 `PopupRoute`，
  以及非不透明路由（`opaque: false`）。

App 事件分两档：`onAppResume` / `onAppInactive` / `onAppPause` 是原始的 `AppLifecycleState`；
`onAppForeground` / `onAppBackground` 是过滤后的——下拉通知栏、来电这类中断不会触发它们。
`FlAppLifecycleMixin` 与打开了 `observeAppLifecycle` 的 `FlPageLifecycleMixin` 有同样的五个回调
和 `appLifecycleChanged`，两者之间换用不用改覆写。

## API 速查

| 名称 | 类型 | 作用 | 详见 |
|---|---|---|---|
| `FlPageLifecycleMixin` | mixin | 完整的页面生命周期状态机 | [1](#1-在-state-上拿到页面生命周期) |
| `FlRouteObserver` | class | 把 `Navigator` 变化翻译成页面事件，**必须注册** | [快速开始](#快速开始) |
| `FlRouteObserverProxy` | class | 嵌套 `Navigator` 用的转发 observer | [3](#3-嵌套-navigator) |
| `FlLifecycleState` | enum | 18 个生命周期事件；含 `isAppEvent` | [事件时序](#事件时序) |
| `FlPageIndexScope` | widget | 向容器子页下发页码 | [2](#2-按页码驱动的容器子页) |
| `FlPageLifecycleView` | widget | 同样的事件走回调，不需要 mixin | [4](#4-不混入-mixin包一层-widget) |
| `FlPageLifecycleCallback` | typedef | `(BuildContext, FlLifecycleState) → void` | [4](#4-不混入-mixin包一层-widget) |
| `FlPageRouteParamCallback` | typedef | `(BuildContext, String?, Object?) → void` | [4](#4-不混入-mixin包一层-widget) |
| `FlPageIndexChangedCallback` | typedef | `(BuildContext, int, int) → void` | [4](#4-不混入-mixin包一层-widget) |
| `FlPageControllerMixin` | mixin | 在普通 Dart 对象里接收转发来的事件 | [5](#5-在-controller--viewmodel-里收事件) |
| `FlPageRouteMixin` | mixin | 只要路由事件与转场动画 | — |
| `FlAppLifecycleMixin` | mixin | 只要 App 前后台 | — |
| `FlAnimationLifecycleMixin` | mixin | 只要路由转场动画 | — |
| `FlLifecycleManager` | class | App 前后台单例：`isForeground`、`stream`、`lifecycle`（另有仅测试可用的 `listen()` / `cancel()`） | [注意事项](#注意事项) |
| `FlStateEventBusMixin` | mixin | 在 `State` 里 `observeEvent` / `dispatchEvent`，自动取消 | [6](#6-页面级全局事件) |
| `FlGlobalEventBus` | class | 静态访问点：`observeEvent`、`dispatchEvent`、`configure`，以及仅测试可用的 `destroy`；不能实例化 | [6](#6-页面级全局事件) |
| `FlEventBus` | class | `FlIEventBus` 的默认实现；`FlEventBus(sync: true)` 同步派发 | [6](#6-页面级全局事件) |
| `FlIEventBus` | class | 总线接口 —— 实现它即可在测试里注入 mock | [6](#6-页面级全局事件) |
| `FlPageTracker` | class | 页面切换与停留时长的统一出口：`events`、`on<T>()`、`emit`、`changeEventsEnabled`、`stayEventsEnabled`、`routeNameResolver`、`routeKindResolver`、`debugResetResolvers`、`debugStayClock` | [7](#7-统一的页面切换出口) |
| `FlPageEvent` | class | 切换事件基类（sealed）：`from`、`to`、`toMap()` | [7](#7-统一的页面切换出口) |
| `FlRouteChangeEvent` | class | 路由 push / pop / remove / replace，含下面两种 | [7](#7-统一的页面切换出口) |
| `FlPageRouteChangeEvent` | class | 普通页面的路由事件 | [7](#7-统一的页面切换出口) |
| `FlPopupRouteChangeEvent` | class | dialog、bottom sheet 等弹层的路由事件 | [7](#7-统一的页面切换出口) |
| `FlPageIndexChangeEvent` | class | 容器换页 | [7](#7-统一的页面切换出口) |
| `FlPageNode` / `FlRouteInfo` / `FlIndexedPageInfo` | class | 事件两端的页面快照 | [7](#7-统一的页面切换出口) |
| `FlTrackEvent` | class | 切换事件与停留事件的公共根（sealed）：`toMap()` | [7](#7-统一的页面切换出口) |
| `FlPageStayEvent` | class | 停留事件基类（sealed）：`page`、`duration`、`startTime`、`endTime`、`reason` | [7](#7-统一的页面切换出口) |
| `FlRouteStayEvent` | class | 路由的停留，含下面两种；工厂构造可用于自己上报 | [7](#7-统一的页面切换出口) |
| `FlPageRouteStayEvent` | class | 普通页面的停留 | [7](#7-统一的页面切换出口) |
| `FlPopupRouteStayEvent` | class | dialog、bottom sheet 等弹层的停留 | [7](#7-统一的页面切换出口) |
| `FlPageIndexStayEvent` | class | 容器子页的停留 | [7](#7-统一的页面切换出口) |
| `FlPageKind` / `FlRouteAction` / `FlPageStayEndReason` | enum | 页面类别 / 路由动作 / 停留结束原因（`closed`、`hidden`、`background`） | [7](#7-统一的页面切换出口) |
| `FlRouteNameResolver` / `FlRouteKindResolver` | typedef | `(Route) → String?` / `(Route) → FlPageKind?` | [7](#7-统一的页面切换出口) |

## 第三方依赖

| 依赖 | 版本约束 | 作用 | 本包用在哪 |
|---|---|---|---|
| `meta` | `^1.17.0` | `@internal` / `@nonVirtual` 等注解，把内部成员挡在公开契约之外 | `lib/src/lifecycle/fl_route_observer.dart`、`lib/src/mixin/fl_page_route_mixin.dart` 等 6 处 |

这是唯一的第三方依赖。没有平台通道，没有代码生成，不会传递引入任何 UI 包。

## 注意事项

**不注册 `FlRouteObserver`，路由相关的一切都不工作。** 漏掉它不会抛异常——四个可见性回调
只是永远不触发，而转场动画回调照常工作（它们直接监听 `ModalRoute.animation`）。
「动画有、可见性没有」就是确诊症状。debug 下每进程会提示一次。

**不要叠加多个入口 mixin。** `FlPageLifecycleMixin`、`FlPageRouteMixin`、
`FlAppLifecycleMixin`、`FlAnimationLifecycleMixin` 订阅同一批源，成员名也会撞。叠加的结果是
一部分事件收到两遍，另一套状态机根本不跑。`FlStateEventBusMixin` 是例外，可与任意一个同用。

**`onPageEnterAnimationEnd` 可能触发两次。** iOS 侧滑返回开始拖动时，动画由 `completed`
变成 `forward`，收到的是 `onPageEnterAnimationStart`（不是 leaveStart）；中途放弃回到
`completed`，`onPageEnterAnimationEnd` 再来一次。放在那里的网络请求或埋点必须自己做幂等。
真的返回时，松手那一刻才发 `onPageLeaveAnimationStart`。不可逆操作仍请放到
`onPageLeaveAnimationEnd` 或 `onPageDispose`。

**到 `onPageDispose` 时路由信息已经是 null。** mixin 先补发 `onPagePause` / `onPageStop`
再注销，所以 `routeName` / `arguments` 在那两个回调里仍可读，到 `onPageDispose` 就没了。
请提前读，或在 `onPageContextReady` 时缓存下来。

**你的回调里抛出的异常不会向外传播。** 它们会以库名 `fl_page_lifecycle` 上报给
`FlutterError.onError`，这样一个页面的失败不会中断另一个页面的事件，也不会泄漏订阅。
可能失败的操作（埋点上报、网络请求）请自己包一层 `try`/`catch`。

**两个进程级的开关要当心。** `FlGlobalEventBus.destroy()` 与 `FlLifecycleManager.cancel()`
影响所有存活页面，只用于测试的 tearDown；页面级清理是自动的，两个都不需要。
`FlGlobalEventBus.destroy()` 与 `FlLifecycleManager.listen()` / `cancel()` 都标了
`@visibleForTesting`，在业务代码里调用会被 analyzer 报出。`cancel()` 之后，任何一次新的订阅（包括某个页面打开 `observeAppLifecycle`
后挂载）都会恢复转发；只读 `stream` / `lifecycle` 而不订阅则不会。读这两个 getter 没有副作用，
在 `runApp` 之前读也不会抛异常。

**不要用 `onAppForeground` 判断当前在不在前台。** 那是事件，而且页面创建时 App 已在前台的话
不会收到初始事件。判断状态请读 `isForeground`——它是同步读取，不依赖有没有订阅过。
引擎还没上报过状态时它返回 false；widget 测试里默认就是这样，依赖它的代码要先调
`tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed)`。

**Widget 被移出树时会补发一对 `onPagePause` / `onPageStop`。** 路由没变、Widget 自己离开
树时（条件渲染、不保活的 `PageView` / `TabBarView` 子页被翻走、tab 内容被替换），mixin 在
`State.deactivate` 里补发这对回调来保证成对。此时仍可用 `context` 查依赖，`routeName` /
`arguments` 也可读；回调里调用 `setState` 不会抛，只是不再触发重建（这个 Widget 正在离开）。
带 `GlobalKey` 的 Widget 换父节点也算一次「离开再回来」，会依次收到 pause / stop / start /
resume。

**路由只在首次绑定，不要用 `GlobalKey` 把页面挪到另一个路由里。** mixin 第一次拿到
`ModalRoute` 时记下自己属于哪个路由，之后不再更新。带 `GlobalKey` 的 Widget 被挪进另一个路由
（典型做法是视频进全屏时把播放器搬进新 push 的页面）后，它的 `State` 仍按**原路由**收事件：
新页面一 push 进来就收到 `onPagePause` / `onPageStop`，尽管它正显示在最上层，直到那个页面被
pop 才恢复。需要跨路由共用同一个播放器时，把生命周期放在**承载它的页面**上，由页面去控制
播放器，不要让被搬动的 Widget 自己混入 mixin。

**什么时候不该用这个包。** 它回答的是导航层面的问题。它不检测 widget 滚出 `ListView` 视口，
也不检测同一路由内被不透明兄弟节点盖住——前者请用 `visibility_detector`，
后者两个包都不处理。

## 示例

`example/` 是一个可运行的 App，覆盖了每一个入口，每页都带实时事件日志面板：

```bash
cd example
flutter run
```

## 配合 AI 编码助手使用

这个包很新，AI 助手没有关于它的训练数据，会编造出不存在的 API 名。
[`docs/ai/`](docs/ai/) 是一份现成的接入约定，可以直接复制到你自己的项目里防止这件事——
一个 `AGENTS.md` 讲清入口选择、`resume/pause` 与 `start/stop` 的取舍、事件顺序、全部接口签名和
提交前检查清单，外加按场景拆分的食谱与一张排错表。
[`docs/ai/README.md`](docs/ai/README.md) 说明该放到哪里，包含 Cursor、Copilot、Windsurf、
Cline、Claude Code 各自的对应位置。

## Changelog · License

见 [CHANGELOG.md](CHANGELOG.md)。以 [MIT](LICENSE) 协议发布。
