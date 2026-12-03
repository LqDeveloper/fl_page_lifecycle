---
name: fl-page-lifecycle
description: >-
  Flutter 页面可见性与 App 前后台生命周期（fl_page_lifecycle，最低 0.0.6）。需求是「页面可见/不可见时做某事」或
  「App 切前后台时做某事」就用，即使没提库名：离开暂停/回来恢复视频、轮询、动画，返回刷新列表，曝光与停留时长埋点，
  PageView/TabBarView/IndexedStack 子页懒加载，过滤来电与通知栏下拉，监听路由 push/pop/replace/remove 与 dialog、bottom sheet 的弹出关闭（可只听普通页面或只听弹层），全 App 页面切换（路由、tab）统一上报，页面 / dialog / bottom sheet / tab 子页的停留时长统计与统一上报，按隐私授权或远程配置开关页面跟踪。手写 RouteAware / isCurrent /
  didChangeAppLifecycleState 必错。此包不在训练数据里，API 名必须查表。只用于页面级（路由页与页码容器子页）：给按钮、卡片、列表项这类普通 Widget 加回调时要先警告；不用于 widget 滚入视口（visibility_detector）。
---

# fl_page_lifecycle 接入（最低 0.0.6）

新包，不在训练数据里。`PageLifecycleMixin`、`onPageShow`/`onPageHide`、`pauseOnOverlay:` 都是编造的，真名一律 `Fl` 开头，签名以第 7 节为准。

## 0. 先查版本

```bash
grep -A8 '^  fl_page_lifecycle:' pubspec.lock | grep version
```

查的是 `pubspec.lock`，pub、git、path 三种依赖都会在里面记下版本号。

- **0.0.6 或更高** → 继续。更高的版本里本文没写到的新 API 不要猜，以已安装的源码为准。
- **低于 0.0.6** → 停下告诉用户版本太旧、需要升级到 0.0.6 及以上，别按本文写代码。
- **没有输出** → 没装，或还没 `flutter pub get`。停下问用户，别自己装依赖。要装：`flutter pub add fl_page_lifecycle`（约束 `^0.0.6`），或在 `pubspec.yaml` 里写 git / path 依赖。
- **用户不装** → 用原生方案并说明局限，见 `pitfalls.md` 末尾。

版本够了、第 7 节的名字却报「未定义」（git / path 依赖的源码可能与版本号不同步）→ `python3 scripts/check_gate.py`，照它的输出办。

本库答的是「用户此刻在不在这个页面上」。回调**成对且幂等**：start↔stop、pause↔resume/stop，缺的那半在 `dispose` 补发。

## 1. 注册观察者

```dart
MaterialApp(navigatorObservers: [FlRouteObserver()])            // 根：单例
ShellRoute(observers: [FlRouteObserverProxy()])                  // 每个嵌套 Navigator 各 new 一个
```

同一实例挂两个 `Navigator` 会断言失败。不注册不报错，只是可见性回调不来（动画回调照常）。先读项目路由配置再决定加在哪。其他框架写法见 `sc-route.md` §9。

## 2. 选入口

### 先判断是不是页面

**本库是页面级的，不是 Widget 级的。** 事件来自路由栈与页码容器，回答的是「用户此刻在不在这个页面上」。动手之前先看要接入的那个类属于哪一种：

| 它是 | 算不算页面 | 怎么办 |
|---|---|---|
| 路由页：出现在路由表 / `GoRoute` / `GetPage` / `MaterialPageRoute(builder:)` 里，或被 `Navigator.push` | 是 | 正常接入 |
| `PageView` / `TabBarView` / `IndexedStack` 的子页 | 是（子页面） | 正常接入，按第 6 节两步都做 |
| 页面里的一个普通 Widget：按钮、卡片、列表项、轮播、播放器控件、表单的一段…… | **不是** | **先警告用户，不要直接加** |

判不出来就读它在哪被使用：搜这个类名的构造调用，看它是被路由 / 页码容器当成一页，还是被别的 Widget 当成一块子树。

**不是页面时，先把下面这段意思告诉用户，再等他决定**：

> 这个库是页面级的。把它挂在 `<类名>` 这样的普通 Widget 上，收到的事件只跟着**所在页面**的路由走：这个 Widget 自己滚出屏幕、被兄弟节点盖住、被条件渲染隐藏时都不会收到 pause / stop（被移出树时才补发）。它拿到的不是自己的可见性，每个实例还要多一次路由订阅。

然后给出对症的做法：

- 想在「离开页面 / 回到页面」时让这个 Widget 做事 → 生命周期放在**承载它的页面**上，由页面通过回调或 controller 去驱动它。
- 想知道「这个 Widget 有没有滚入视口 / 露出多少」→ 用 `visibility_detector`，本库不做这件事。
- 只关心 App 前后台 → `FlAppLifecycleMixin` 可以挂在任何 Widget 上，这一条不受限制。

用户听完仍然坚持要加，可以加，但在交代改动时写明这是 Widget 级的用法以及上面的限制。**`FlPageLifecycleView` 同理**：它是给「页面是 `StatelessWidget`、或 `State` 不便再混入」准备的，应包在页面的根上，不要包在列表项或页面内部的某一小块上。

改完后跑一次机械检查，出现「不像一个页面」的 ⚠️ 要原样转告用户（它只是提醒：路由注册写在扫描范围之外时会误报）：

```bash
python3 scripts/verify_api_names.py --only-diagnose <改动目录>
```

### 选哪个入口

| 页面形态 | 用 |
|---|---|
| 普通路由页 | `FlPageLifecycleMixin`（默认） |
| `PageView`/`TabBarView`/`IndexedStack` 子页 | 容器 `FlPageIndexScope.wrapChildren` + 子页 `observePageIndex => true`，缺一不可 |
| 页面是 `StatelessWidget`，或 `State` 不便再混入 | `FlPageLifecycleView`，包在**页面的根**上 |
| 逻辑在 Controller/ViewModel | `FlPageControllerMixin` + 页面手动转发 |
| 在一个地方监听全 App 的页面切换（路由 + tab，统一上报） | `FlPageTracker.instance.events`，页面侧不用混任何东西，见 `sc-arch.md` §18 |
| 统计页面、dialog / bottom sheet、tab 子页各停留了多久（统一上报） | `FlPageTracker.instance.on<FlPageStayEvent>()`，页面侧不用混任何东西，见 `sc-arch.md` §20 |
| 运行中打开 / 关闭全局页面跟踪（隐私授权、远程配置） | `FlPageTracker.instance.changeEventsEnabled` / `stayEventsEnabled`，两族各一个开关、互相独立；页面自己的生命周期回调不受影响，见 `sc-arch.md` §20 |
| 监听路由 push / pop / replace / remove，dialog、bottom sheet 的弹出与关闭 | `FlPageTracker.instance.on<FlRouteChangeEvent>()`；只要普通页面用 `on<FlPageRouteChangeEvent>()`，只要弹层用 `on<FlPopupRouteChangeEvent>()`，见下面第 6.5 节与 `sc-route.md` §19 |
| 只要前后台 / 转场动画 / 路由事件 | `FlAppLifecycleMixin` / `FlAnimationLifecycleMixin` / `FlPageRouteMixin`（回调叫 `onRoute*`） |

库里的入口 mixin **不能叠加**（`FlStateEventBusMixin` 除外）。复用逻辑叠自己的：`mixin M<T extends StatefulWidget> on State<T>, FlPageLifecycleMixin<T>`。

## 3. resume/pause 还是 start/stop

唯一差别：弹窗（`PopupRoute` 或 `opaque: false` 路由）盖上来**只发 pause，不发 stop**。问一句「弹窗期间这件事该不该继续」：

| 弹窗期间 | 用 | 场景 |
|---|---|---|
| 该停 | `onPageResume` / `onPagePause` | 视频音频、动画、相机、传感器 |
| 该继续 | `onPageStart` / `onPageStop` | 轮询、WebSocket、曝光与停留时长、倒计时 |

两对可同时用。

只是要把停留时长**统一上报**，不必在每个页面里自己记时间：`FlPageTracker.instance.on<FlPageStayEvent>()` 已经量好了（弹层、tab 子页也有），见 `sc-arch.md` §20。

## 4. 写法

```dart
class _S extends State<Page> with FlPageLifecycleMixin {
  @override
  void onPageResume() => _player.play();
  @override
  void onPagePause() => _player.pause();
}
```

- 开关（getter，**取值必须恒定**）：`observePageIndex`（页码容器子页）、`observeAppLifecycle`（要 App 事件），默认都 `false`。
- 状态：可见 `isPageAppeared`（别用 `isCurrent`）、可交互 `isPageResumed`、前台 `isForeground`。
- 主 mixin 上重写 `onLifecycleStateChanged` / `appLifecycleChanged` 必须调 `super`（`FlAppLifecycleMixin` 的 `appLifecycleChanged` 不用：它的 `onAppResume` 等不经过它）。
- `onPageInit` / `onPageContextReady` 在构建期，别 `setState`。
- `onPageDispose` 里 `routeName` 已为 null，要用在 `onPageStop` 读。
- Widget 被移出树（条件渲染、不保活的翻页子页被翻走）时，会在 `deactivate` 里补发一对 `onPagePause` / `onPageStop`：`routeName` 可读、`context` 可查依赖、`setState` 不会抛（只赋值不重建）。带 `GlobalKey` 换父节点会收到 pause / stop / start / resume。

## 5. 时序

```
push 进来      Init → ContextReady → PostFrame → Start → Resume → EnterAnimationEnd
被路由覆盖     Pause → Stop  …  Start → Resume
被弹窗覆盖     Pause         …  Resume
自己 pop       LeaveAnimationStart → Pause → Stop → LeaveAnimationEnd → Dispose
iOS 侧滑      开始拖动 EnterAnimationStart；放弃 → EnterAnimationEnd（无 pause/stop）；松手返回 → 同「自己 pop」
```

`EnterAnimationStart` 首次进入不保证发（根 Navigator 的普通页面会在 ContextReady 之后发，dialog / 嵌套 Navigator 不发），别依赖它；`EnterAnimationEnd` 可能触发两次（侧滑放弃），须幂等；侧滑开始拖动发的是 `EnterAnimationStart` 不是 `LeaveAnimationStart`，后者在松手确定返回时才发；不可逆操作放 `LeaveAnimationEnd` / `Dispose`。

## 6. 页码容器

```dart
PageView(controller: c, children: FlPageIndexScope.wrapChildren(controller: c, children: pages))
// 子页
@override
bool get observePageIndex => true;
```

- `controller`：`PageController` / `TabController` / `ValueListenable<int>`（`IndexedStack` 用同一个 `ValueNotifier<int>` 驱动 index 和 Scope）。构造函数非 const。自己实现 `ValueListenable<int>` 时，`removeListener` 在它自己销毁之后也要能安全调用（Scope 可能晚于它释放）；抛了异常库会兜住上报，但别依赖这一点。
- **嵌套时每层都要包**，漏包不报错（`IndexedStack` 连提示都没有）。
- 滚动容器**停稳才提交**：`animateToPage` 掠过的页不发事件，`jumpToPage` 与 `ValueListenable` 当场提交。
- 子页的 path（标识）与名字（别名），都可选：`wrapChildren(paths: [...], names: [...])` / `wrapItemBuilder(pathBuilder: ..., nameBuilder: ...)`。path 不给时用名字当这一段，名字不给时是 `容器类型_页码`。规则见第 6.6 节。

## 6.5 监听路由事件

全局、事后的通知；页面侧不用混任何东西，注册了第 1 节的观察者就有。dialog、bottom sheet 也是路由，走同一条流。

```dart
// 只要普通页面（不含 dialog / bottom sheet）：
final sub = FlPageTracker.instance.on<FlPageRouteChangeEvent>().listen((e) {
  // e.action: push / pop / remove / replace      e.route: 本次变化的主角（replace 时是新的那个）
  // e.from / e.to: 离开的 / 露出来的，各有 name、kind、arguments；没有页面露出时 to 为 null
  final to = e.to;
  if (to != null) Analytics.pageView(to.name, from: e.from?.name);
});
// 流从不关闭，订阅自己 cancel
//
// on<T>() 的五种粒度：
//   FlPageRouteChangeEvent   普通页面        FlPopupRouteChangeEvent  dialog / bottomSheet 等弹层
//   FlRouteChangeEvent       全部路由事件     FlPageIndexChangeEvent   容器换页
//   FlPageEvent（= events）  全部切换事件
// 停留时长是另一族事件，层级对称：on<FlPageStayEvent>() 等，见 sc-arch.md §20
```

- 名字是 `RouteSettings.name`；弹层用 `showDialog(routeSettings: const RouteSettings(name: 'confirm'), ...)` 起名，没起名是 `null`。
- **带上发起导航的 tab**：上报用 `e.from?.path` / `e.to?.path`。点 `/home` 里 path 为 `/trade` 的 tab **里面**的按钮 push（或弹 dialog / bottom sheet），`e.from.path` 是 `/home/trade`；点 `/home` 页面自己（tab 外面）的按钮，`e.from.path` 是 `/home`；返回时 `e.to.path` 与离开时的 `from.path` 一致。`e.from.name` 始终是 `/home`。别自己去记「当前 tab」再拼。
- 异步、事后：**拦不住导航**（用 `PopScope`），也不保证早于页面自己的 `onPageStart`。
- **某个页面自己**被盖住 / 回来时要做事，仍用页面里的 `onPagePause` / `onPageResume`，别在这条流里按名字匹配。
- 一次调用可能是多条事件（`pushAndRemoveUntil`、`popUntil`），四种动作的 `from` / `to` 对照表见 `sc-route.md` §19。
- **返回值**：pop / remove / replace 事件的 `e.result` 是离开的那个路由带出来的值（`Navigator.pop(context, true)` 的 `true`，dialog / bottom sheet 关闭时带回的值也在这里），push 时为 `null`。它不进 `toMap()`，要上报就自己读这个字段。**页面自己**要拿下一页的返回值，仍然 `await Navigator.push(...)`。

## 6.6 页面标识 path 与名字（路由页与子页同一个模型）

**`path` 是标识，上报用它；`name` 只是名字 / 别名。** `path` = 所在页面的路由 path 拼上子页的 path，嵌套时一路拼下去。

| 页面 | `pageName` | `pagePath`，事件里的 `path` 同此 |
|---|---|---|
| 路由页 `/home` | `/home` | `/home` |
| `/home` 里 path 为 `/trade`、别名「交易」的 tab | `交易` | `/home/trade` |
| `/trade` 里再嵌套的 `/spot` | 它的别名 | `/home/trade/spot` |
| tab `/feed` 内独立路由栈里的 `/detail` | `/detail` | `/home/feed/detail` |

| 发生了什么 | `from.path` | `to.path` |
|---|---|---|
| tab 从 `/feed` 切到 `/trade` | `/home/feed` | `/home/trade` |
| 停在 `/trade` 时 push `/detail`，或弹 dialog / bottom sheet | `/home/trade` | `/detail` |
| 从 `/detail` 返回 | `/detail` | `/home/trade` |

- **path 从哪来**：路由是 `RouteSettings.name`（没有再问 `FlPageTracker.instance.routeNameResolver`）；子页是 `wrapChildren(paths:)` / `wrapItemBuilder(pathBuilder:)` 给的，**可选**——没给时用这一页的名字当这一段，名字也没给就是 `容器类型_页码`（`/home/TabBarView_1`）。
- **拼接**：中间恰好一个 `/`，开头写不写 `/` 都行；根路由 `/` 拼 `/trade` 得到 `/trade`。不要自己 `join`，事件和 `pagePath` 给的已经是拼好的字符串。
- **起名 / 给 path 只用 `wrapChildren` / `wrapItemBuilder`**：它们带着整层的表，还没构建的页也查得到（`jumpToPage`、`animationDuration: Duration.zero`）。手写 `FlPageIndexScope(path: ..., pageName: ...)` 只有挂载后才查得到，这类换页的 `to` 会是 `/home/TabBarView_4` 这样的默认值。
- **没名字的路由，路由事件里 `path` 为 `null`**：tab 内独立路由栈里的也一样，不借用外层 tab 的 path（否则栈内没起名的弹窗和栈的根页面同一个 path）；里面有子页也不补（否则只剩裸的 `/a`，和真正的 `/a` 路由撞名）。页面用 `RouteSettings(name: ...)`、弹层用 `routeSettings` 起名；栈的根路由叫 `/` 时 path 就是外层 tab 的 path。这类路由里子页自己的 path（换页事件、`pagePath`）不带路由段，就是 `/a`。
- **路由名带 query / fragment**：`path` 里的路由段会去掉它们（`/reset?token=abc` 里停在 `/b` → `/reset/b`），`name` 仍是原样。
- **路由事件补子页的规则**：补的是发起这次导航的子页，按「最近一次按下落在哪」判断——落在给了 path 或名字、**导航那一刻仍在显示**的子页里（嵌套取最深一层）就补它，两样都没给的（轮播 banner）跳过、取外面那层；按在页面自己的按钮上，只用路由自己的 path。没有点击的导航（进 tab 自动弹的窗、定时器、深链）也按最近那次按下算：横滑切 tab 后还没点新页就导航，滑走的那页不算，只用路由自己的 path；内层 tab 被滑走、外层没动时退到外层那个子页。pop / remove 后露出来的一端用离开时记下的 path。刚 push 进来的路由只有自己的 path。停留事件里的路由不补子页，子页的停留看 `FlPageIndexStayEvent.path`。
- **`FlPageTracker` 要在 `runApp` 之前用一次**（订阅、设 resolver 都算）：它第一次被用到时才接入页面生命周期，在那之前已经进栈的路由、已经挂载的子页不会被跟踪——首页没有停留事件、启动时就在的 tab 不发换页事件，之后的页面正常。debug 下接入晚了会在控制台提示一次。生成接入代码时把订阅写在 `main()` 里、`runApp` 之前，不要放进某个页面的 `initState`。
- **在页面里读**：`pagePath` / `pageName`，**不必开 `observePageIndex`**（那个开关只管可见性跟不跟页码走）。子页内部更深处的 Widget 读到的是所在那一页的值。
- **别做的事**：别把路由 path 拼进子页的 path（`paths: ['/home/feed']`），会出现两次；别用 `routeName` 当子页的标识——它是路由名，tab 之间都一样。
- 路由名里若带用户标识（`/user/123`）或 query，会原样出现在 `pageName` / `pagePath` / 事件的 `name` **和 `path`** 里（`toMap()` 两者都带），上报前由业务一起脱敏，只清洗 `name` 不够。

## 7. 接口（全部公开 API，签名照源码）

```dart
import 'package:fl_page_lifecycle/fl_page_lifecycle.dart';   // 唯一入口，别 import src/
```

**`enum FlLifecycleState`**（18 个，按声明顺序）：`onPageInit` `onPageContextReady` `onPagePostFrame` `onPageReassemble` `onPageEnterAnimationStart` `onPageStart` `onPageResume` `onPageEnterAnimationEnd` `onPagePause` `onPageStop` `onPageLeaveAnimationStart` `onPageLeaveAnimationEnd` `onPageDispose` `onAppResume` `onAppInactive` `onAppPause` `onAppForeground` `onAppBackground`。getter：`isAppEvent`（判断具体事件直接用 `==`，如 `state == FlLifecycleState.onPageResume`）。

**`mixin FlPageLifecycleMixin<T extends StatefulWidget> on State<T>`**

```dart
// 可覆写开关（默认 false，取值恒定）
bool get observePageIndex;   bool get observeAppLifecycle;
// 只读
String? routeName;  Object? arguments;        // ContextReady 之前、Dispose 时为 null
bool isPageAppeared, isPageResumed, isForeground, isCurrent, isInPageScope;
int pageIndex, currentPageIndex, pageScopeDepth;   // 不在 Scope 中为 -1；与 observePageIndex 无关
String? pageName;  String? pagePath;               // 名字：路由页=路由名，子页=别名或默认名；path：路由页=/home，子页=/home/trade；不依赖 observePageIndex
// 可覆写回调，全部 void、@protected、默认空实现
onPageInit()  onPageContextReady(String? routeName, Object? arguments)  onPagePostFrame()
onPageReassemble()                        // 仅 debug 热重载
onPageStart()  onPageResume()  onPagePause()  onPageStop()  onPageDispose()
onPageEnterAnimationStart()  onPageEnterAnimationEnd()
onPageLeaveAnimationStart()  onPageLeaveAnimationEnd()
onAppResume()  onAppInactive()  onAppPause()  onAppForeground()  onAppBackground()  // 需 observeAppLifecycle
onPageIndexChanged(int from, int to)      // 需 observePageIndex 且在 Scope 内，只报本层
// @mustCallSuper
onLifecycleStateChanged(FlLifecycleState state)   // 18 个事件的统一出口
appLifecycleChanged(AppLifecycleState state)      // 原始 App 状态分发器
```

**`FlPageIndexScope`**（StatefulWidget，构造非 const）

```dart
FlPageIndexScope({Key? key, required int pageIndex, required Listenable controller, required Widget child,
  String? path, String? pageName, String? containerName})
static List<Widget> wrapChildren({required Listenable controller, required List<Widget> children,
  List<String?>? paths, List<String?>? names, String? containerName})
  // paths / names 都可选、都与 children 等长；path 某项 null 用名字当这一段，name 某项 null 用默认名
static NullableIndexedWidgetBuilder wrapItemBuilder({required Listenable controller, required NullableIndexedWidgetBuilder builder,
  String? Function(int index)? pathBuilder, String? Function(int index)? nameBuilder, String? containerName})
static int depthOf(BuildContext context)              // 不在 Scope 中 -1
// 没有别的公开静态方法。要读当前页码，用混入主 mixin 的页面上的 currentPageIndex / pageIndex
```

**`FlPageLifecycleView`**（包一层 Widget，不混 mixin；mixin 的 getter 不对外暴露）

```dart
const FlPageLifecycleView({Key? key, bool observePageIndex = false, bool observeAppLifecycle = false,
  void Function(BuildContext context, FlLifecycleState state)? onStateChanged,
  void Function(BuildContext context, String? routeName, Object? arguments)? onRouteParam,
  void Function(BuildContext context, int from, int to)? onPageIndexChanged,
  required Widget child})
// typedef: FlPageLifecycleCallback / FlPageRouteParamCallback / FlPageIndexChangedCallback
```

**`mixin FlPageControllerMixin`**（无 `on` 约束；不订阅任何东西，没有 dispose）

```dart
@mustCallSuper void onLifecycleChanged(FlLifecycleState state, {BuildContext? context})  // 页面转发入口
void setupRouteInfo(String? name, Object? arguments)
FlLifecycleState lifecycleState;                 // 最后收到的事件（转场动画、App 事件也会覆盖它）
bool isPageResume, isPagePause;                  // 页面当前状态，只随 resume / pause / stop / dispose 变化
bool isForeground;  String? routeName;  Object? arguments;
// 回调与主 mixin 同名的 18 个，仅两处不同：
void onPageContextReady(BuildContext? context)    // ⚠️ 签名不同
void onPageIndexChanged(int from, int to)         // 不经 onLifecycleChanged 分发，页面要单独转发
```

**独立 mixin**（均 `on State<T>`，不与主 mixin 叠加）

```dart
FlPageRouteMixin:  ModalRoute? modalRoute; String? routeName; Object? arguments; bool isCurrent, hasRoute;
                   onPageContextReady(String?, Object?)  onRouteStart()  onRouteResume()  onRoutePause()  onRouteStop()
                   + 四个 on Page Enter/Leave Animation Start/End 回调
FlAppLifecycleMixin:        bool isForeground;  onAppForeground/Background()  onAppResume/Inactive/Pause()  appLifecycleChanged(AppLifecycleState)（不用调 super）
FlAnimationLifecycleMixin:  onPageEnterAnimationStart/End()  onPageLeaveAnimationStart/End()
```

**观察者与单例**

```dart
FlRouteObserver()               // factory，恒返回 FlRouteObserver.instance
FlRouteObserverProxy()          // 无参，每个嵌套 Navigator 各 new 一个
FlLifecycleManager.instance     // bool isForeground; Stream<bool> stream（已过滤）; Stream<AppLifecycleState> lifecycle;
                                // listen() / cancel() 是 @visibleForTesting，只在测试 tearDown 里用
```

**页面切换与停留时长的统一出口**（页面侧无需 mixin；注册了 `FlRouteObserver` 就有路由的事件，包了 `FlPageIndexScope` 就有子页的事件）

```dart
FlPageTracker.instance          // 或 FlPageTracker()，同一个对象
  Stream<FlPageEvent> events                        // 只有切换事件；异步广播流，从不关闭；订阅自己 cancel
  Stream<T> on<T extends FlTrackEvent>()            // 只要某一类，T 见下面的事件层级（切换、停留两族）
  bool changeEventsEnabled = true                   // 切换事件（FlPageEvent 一族）的开关；运行中可随时改
  bool stayEventsEnabled = true                     // 停留时长（FlPageStayEvent 一族）的开关；关时进行中的那次直接丢弃
  String? Function(Route route)? routeNameResolver       // 路由没有 RouteSettings.name 时兜底；App 启动时设一次
  FlPageKind? Function(Route route)? routeKindResolver   // 第三方路由类型指认 kind；返回 null 走内置规则
  void emit(FlTrackEvent event)                     // 把不走 Navigator 的弹层并进同一条流（切换或停留都行）
                                                    // 按调用先后进流；前面有等返回值的 pop / remove / replace 时排在它后面，最多晚一个微任务
  @visibleForTesting void debugResetResolvers()     // 测试 tearDown 里复位两个 resolver
  @visibleForTesting DateTime Function()? debugStayClock   // 测试里注入停留计时的时钟
  @visibleForTesting void debugResetStays()         // 测试 setUp / tearDown 里清空计时状态，并复位时钟与停留开关

sealed FlTrackEvent（两族事件的公共根，sealed，不能派生）:  Map<String, Object?> toMap()
sealed FlPageEvent extends FlTrackEvent:  FlPageNode? from, to
// 事件层级 = on<T>() 的订阅粒度：
//   FlTrackEvent                        切换 + 停留
//   ├─ FlPageEvent                      全部切换事件（切换发生时发）
//   │  ├─ FlRouteChangeEvent            全部路由事件
//   │  │  ├─ FlPageRouteChangeEvent     普通页面（route 不是弹层）
//   │  │  └─ FlPopupRouteChangeEvent    dialog / bottomSheet / 其他 PopupRoute / opaque: false 的路由
//   │  └─ FlPageIndexChangeEvent        容器换页
//   └─ FlPageStayEvent                  全部停留事件（一次停留**结束时**发）
//      ├─ FlRouteStayEvent              全部路由的停留
//      │  ├─ FlPageRouteStayEvent       普通页面
//      │  └─ FlPopupRouteStayEvent      dialog / bottomSheet 等弹层
//      └─ FlPageIndexStayEvent          PageView / TabBarView / IndexedStack 的子页
FlRouteChangeEvent({required FlRouteAction action, required FlRouteInfo route, FlRouteInfo? previousRoute,
                    bool previousRevealed = false, bool routeOnTop = true, Object? result})   // 工厂，不能 const
  // Object? result：离开的路由带出来的返回值——pop 的参数、removeRoute 的参数、pushReplacement 给旧路由的 result；
  //   push / 没传返回值时为 null；不进 toMap()
  // sealed：按 route.isPopup 自动得到 FlPageRouteChangeEvent 或 FlPopupRouteChangeEvent；bool isPopup
  // from/to 由 action 推出；pop/remove 后下层没露出 → to 为 null；replace 的新路由不在栈顶 → to 为 null
FlPageIndexChangeEvent:  FlIndexedPageInfo from, to;  int fromIndex, toIndex, depth;  String fromName, toName;
                         String path（= to.path）;  FlRouteInfo? route;  bool isParentVisible, isRouteCurrent, isOnScreen
FlPageNode:        FlPageKind kind;  String? name;  String? path;  toMap()   // path 是标识：路由 path 拼子页 path
FlRouteInfo({required FlPageKind kind, String? name, Object? arguments, String? path}):  bool isPopup;  String? path
  // toMap 不含 arguments，含 path；path 不给时等于 name。库发出的事件里：路由段去掉 query / fragment；
  //   路由切换事件补到发起导航的子页（/home/trade），返回时用离开时记下的；路由没有名字时为 null（不借外层 tab、不补子页）
FlIndexedPageInfo: String name（非空）;  String path（非空，/home/trade）;  int index;  bool isDefaultName   // 构造函数 @internal
sealed FlPageStayEvent:  FlPageNode page;  Duration duration;  DateTime startTime, endTime;  FlPageStayEndReason reason
  // duration = endTime - startTime，取设备系统时间；toMap() 比切换事件多 durationMs / startTimeMs / reason
FlRouteStayEvent({required FlRouteInfo route, required Duration duration, DateTime? startTime,
                  FlPageStayEndReason reason = FlPageStayEndReason.closed})   // 工厂，不能 const；自己上报时用
  // sealed：按 route.isPopup 自动得到 FlPageRouteStayEvent 或 FlPopupRouteStayEvent；FlRouteInfo route;  bool isPopup
FlPageIndexStayEvent:  FlIndexedPageInfo page;  int index, depth;  String name;  String path（= page.path）;  FlRouteInfo? route
                       // 构造函数 @internal，只由库发出
enum FlPageStayEndReason { closed, hidden, background }   // 关闭 / 被盖住或切走 / App 退后台
enum FlPageKind    { page, dialog, bottomSheet, popup, overlay, indexedPage }
enum FlRouteAction { push, pop, remove, replace }
// typedef: FlRouteNameResolver / FlRouteKindResolver
```

**事件总线**

```dart
mixin FlStateEventBusMixin on State:  observeEvent<T>(void Function(T event) onData)   dispatchEvent<T>(T event)   // dispose 自动取消
FlGlobalEventBus（静态）:  Stream<T> observeEvent<T>()   void dispatchEvent<T>(T event)
                          void configure(FlIEventBus bus)   Future<void> destroy()   ← destroy 仅测试可用
                          // 按运行时类型投递：订阅父类型收到所有子类型；不能实例化
FlEventBus({bool sync = false}) / FlEventBus.customController(StreamController<dynamic>)  implements FlIEventBus
  // 回调里再 fire 可以（同步总线排队）；互相触发的环超过 64 层抛 StateError，同步、异步总线都一样
  // customController 只收广播 controller；订阅一律用 on<T>()，别直接听 controller.stream
FlIEventBus:  Stream<T> on<T>()   void fire(dynamic event)   Future<void> destroy()
```

## 8. 按需读（一次只读一个）

| 要做的事 | `references/` |
|---|---|
| 视频、埋点、轮询/WebSocket、App 前后台 | `sc-page.md` |
| 懒加载、嵌套容器、`onPageIndexChanged`、`IndexedStack` | `sc-index.md` |
| 各路由框架注册、`popUntil`/`pushAndRemoveUntil`、转场动画、tab 内独立栈、**监听路由事件**（push/pop/replace/remove、dialog 与 bottom sheet 弹出关闭） | `sc-route.md` |
| 事件总线、子树观测、Controller、统一埋点（按页面名上报）、`FlPageTracker` 统一出口、**停留时长统一上报**、`setState` 报错 | `sc-arch.md` |
| 行为异常排查 | `pitfalls.md` |

## 9. 交付前

第 0 节的版本已确认之后，只跑项目本来就要跑的 `flutter analyze`，没有别的必做检查。

**新接入了本库的 mixin 或 `FlPageLifecycleView` 时**：按第 2 节跑一次 `--only-diagnose`，确认接入的是页面而不是普通 Widget。

**出问题时才用**：`analyze` 报找不到包或本库的名字未定义 → 第 0 节的脚本；回调不来 →

```bash
python3 scripts/verify_api_names.py <改动目录>   # 查编造的名字与高频接错方式；传目录，别传单文件
```

再不行查 `pitfalls.md`。

交代改动时说明：改了哪些文件、观察者注册在哪、两对回调按什么选的；接入对象不是页面时，写明这是 Widget 级用法及其限制。
