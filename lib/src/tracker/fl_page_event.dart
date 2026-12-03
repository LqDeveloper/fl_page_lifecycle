import 'package:meta/meta.dart';

part 'fl_page_stay_event.dart';

/// 一个「页面」是什么东西。
///
/// 前五种由路由推出（见 `FlPageTracker.describeRoute`），[indexedPage] 是
/// `PageView` / `TabBarView` / `IndexedStack` 的某一页。
enum FlPageKind {
  /// 普通的不透明路由页面。
  page,

  /// 对话框：`showDialog` / `showGeneralDialog` / `showCupertinoDialog`。
  dialog,

  /// 模态底部弹层：`showModalBottomSheet`。
  bottomSheet,

  /// 其余 `PopupRoute`：`showMenu`、`showCupertinoModalPopup` 等。
  popup,

  /// 不是 `PopupRoute`、但 `opaque: false` 的路由（下层页面仍然可见）。
  overlay,

  /// `PageView` / `TabBarView` / `IndexedStack` 中的一页。
  indexedPage,
}

/// 路由栈发生了哪种变化，与 `NavigatorObserver` 的四个回调一一对应。
enum FlRouteAction {
  /// `Navigator.push` 及其变体。
  push,

  /// `Navigator.pop` 及其变体。
  pop,

  /// `Navigator.removeRoute`，或 `pushAndRemoveUntil` 清掉的那些路由。
  remove,

  /// `Navigator.pushReplacement` / `Navigator.replace`。
  replace,
}

/// 事件里的一个端点：从哪来（`from`）或到哪去（`to`）。
///
/// 只描述「是什么、叫什么」，路由与子页各自的细节在子类
/// [FlRouteInfo] / [FlIndexedPageInfo] 上。
///
/// `sealed`：只有 [FlRouteInfo] 与 [FlIndexedPageInfo] 两种，包外不能派生，
/// 对它做 `switch` 时编译器会检查是否穷举。
@immutable
sealed class FlPageNode {
  /// 供子类调用。
  const FlPageNode({required this.kind, required this.name});

  /// 这是哪一类页面。
  final FlPageKind kind;

  /// 页面名字。路由没有设置 `RouteSettings.name`、也没有配置
  /// `FlPageTracker.routeNameResolver` 时为 null；子页永远非空。
  final String? name;

  /// 页面的标识：所在页面的路由 path 拼上子页的 path，如 `/home/trade`。
  ///
  /// 路由与子页用同一条规则，上报时直接用它；[name] 只是名字 / 别名。拼接时
  /// 中间恰好一个 `/`（根路由 `/` 拼 `/trade` 得到 `/trade`）。路由没有名字时
  /// 为 null（嵌套栈里的也一样，不借用外层 tab 的 path），除非它当时停在一个
  /// 给了 path 或名字的子页上。
  String? get path;

  /// 转成只含基础类型的 Map，方便直接交给埋点 SDK。
  Map<String, Object?> toMap();
}

/// 一个路由的快照：普通页面、dialog、bottom sheet 都是它。
final class FlRouteInfo extends FlPageNode {
  /// 手动构造一个路由快照。
  ///
  /// 库内部由 `FlPageTracker.describeRoute` 创建；包外只在需要通过
  /// `FlPageTracker.emit` 上报**不走 `Navigator` 的弹层**（基于 `OverlayEntry`
  /// 的弹窗库、`Scaffold.showBottomSheet` 的持久型弹层）时才需要自己构造。
  ///
  /// [path] 不给时等于 [name]。
  const FlRouteInfo({
    required super.kind,
    super.name,
    this.arguments,
    String? path,
  }) : _path = path;

  /// `RouteSettings.arguments`。
  final Object? arguments;

  final String? _path;

  /// 这个路由的标识，上报用它。
  ///
  /// | 场景 | [name] | `path` |
  /// |---|---|---|
  /// | 普通路由 `/detail` | `/detail` | `/detail` |
  /// | 点 `/home` 的 `/trade` 子页里的按钮 push / 弹 dialog，`from` | `/home` | `/home/trade` |
  /// | 点 `/home` 自己（子页外面）的按钮 push，`from` | `/home` | `/home` |
  /// | 从 `/detail` 返回到上面那一页，`to` | `/home` | 与离开时的 `from` 相同 |
  /// | 嵌套 tab：点 `/trade` 里的 `/spot` 子页的按钮 | `/home` | `/home/trade/spot` |
  /// | tab 内独立路由栈里的 `/detail` | `/detail` | `/home/feed/detail` |
  ///
  /// - 子页只在**路由切换事件**（`FlRouteChangeEvent`）里补，补的是**发起这次导航
  ///   的子页**：最近一次按下落在其中、导航那一刻仍在显示、给了 path 或名字的子页
  ///   里嵌套最深的那一页。按在页面自己的按钮上只用路由自己的 path；没有点击的
  ///   导航（定时器、深链）也按最近那次按下算，横滑切 tab 后滑走的那一页不算。
  ///   两样都没给的子页（轮播 banner 等）不算。停留事件、换页事件里的路由只到
  ///   路由自己为止。
  /// - pop / remove 后露出来的那一端（`to`）用它上次离开时记下的 path，返回时与
  ///   离开时的 `from` 一致。刚 push 进来的路由，`path` 就是路由自己的。
  /// - 每一段都是原样的路由名 / 子页 path，带 query 或用户标识时要和 [name] 一起
  ///   清洗后再上报。
  @override
  String? get path => _path ?? name;

  // 有意不携带原始 `Route`：监听者只需要名字、类别、参数，而 `Route` 能拿到
  // `navigator` 并直接操作路由栈，还会让被缓存的事件一直留住已经 pop 掉的页面。

  /// 是不是弹层（[FlPageKind.dialog] / [FlPageKind.bottomSheet] /
  /// [FlPageKind.popup] / [FlPageKind.overlay]）：盖上来之后下层页面仍然可见。
  bool get isPopup => kind != FlPageKind.page && kind != FlPageKind.indexedPage;

  /// 不含 [arguments]：它可以是任意对象，不保证能被 JSON 编码。
  /// 需要上报参数时由监听方自行读取 [arguments] 并转换。
  @override
  Map<String, Object?> toMap() => <String, Object?>{
    'kind': kind.name,
    'name': name,
    'path': path,
  };

  @override
  String toString() {
    final path = this.path;
    // 只在 path 比路由名多出子页时才写出来，普通路由保持原样。
    return path != name
        ? 'FlRouteInfo(${kind.name}, $name, path: $path)'
        : 'FlRouteInfo(${kind.name}, $name)';
  }
}

/// `PageView` / `TabBarView` / `IndexedStack` 中某一页的快照。
final class FlIndexedPageInfo extends FlPageNode {
  /// 构造一个子页快照。只由 `FlPageIndexScope` 创建，不属于公开 API。
  @internal
  const FlIndexedPageInfo({
    required String super.name,
    required this.index,
    required this.isDefaultName,
    required this.path,
  }) : super(kind: FlPageKind.indexedPage);

  /// 永远非空：没有显式起名时是 `容器类型_页码`，如 `TabBarView_1`。
  @override
  String get name => super.name!;

  /// 该页在所属容器中的下标。
  final int index;

  /// [name] 是不是自动生成的默认名字（`容器类型_页码`）。
  ///
  /// 上报时可据此过滤掉没有起名的页（例如页面内部的轮播 banner）。
  final bool isDefaultName;

  /// 这一页的标识：所在页面的路由 path 拼上这一页的 path，如 `/home/trade`；
  /// 嵌套时一路拼下去（`/home/trade/spot`）。
  ///
  /// 这一页自己的那一段取 `wrapChildren(paths:)` / `wrapItemBuilder(pathBuilder:)`
  /// 给的 path；没给时用 [name]（没起名就是默认名字，如 `/home/TabBarView_1`）。
  @override
  final String path;

  @override
  Map<String, Object?> toMap() => <String, Object?>{
    'kind': kind.name,
    'name': name,
    'path': path,
    'index': index,
    'isDefaultName': isDefaultName,
  };

  @override
  String toString() => 'FlIndexedPageInfo($name, index: $index)';
}

/// `FlPageTracker` 上**所有**事件的根：页面切换（[FlPageEvent]）与停留时长
/// （[FlPageStayEvent]）两族。
///
/// 类型的层级就是订阅的粒度，`FlPageTracker.on<T>()` 传哪一层就收哪一类：
///
/// ```
/// FlTrackEvent                         全部事件（切换 + 停留）
/// ├─ FlPageEvent                       全部页面切换
/// │  ├─ FlRouteChangeEvent             全部路由切换
/// │  │  ├─ FlPageRouteChangeEvent      普通页面（不含弹层）
/// │  │  └─ FlPopupRouteChangeEvent     dialog、bottom sheet 等弹层
/// │  └─ FlPageIndexChangeEvent         PageView / TabBarView / IndexedStack 换页
/// └─ FlPageStayEvent                   全部停留时长
///    ├─ FlRouteStayEvent               全部路由的停留
///    │  ├─ FlPageRouteStayEvent        普通页面的停留
///    │  └─ FlPopupRouteStayEvent       dialog、bottom sheet 等弹层的停留
///    └─ FlPageIndexStayEvent           PageView / TabBarView / IndexedStack 子页的停留
/// ```
///
/// `sealed`：包外不能派生，对它做 `switch` 时编译器会检查是否穷举。
@immutable
sealed class FlTrackEvent {
  const FlTrackEvent();

  /// 转成只含基础类型的 Map，方便直接交给埋点 SDK。
  Map<String, Object?> toMap();
}

/// 所有页面切换事件的基类，从 `FlPageTracker.events` 这一个出口发出。
///
/// 只做统一上报时读 [from] / [to] / [toMap] 就够了；需要细节再按子类型匹配。
///
/// 类型的层级就是订阅的粒度，`FlPageTracker.on<T>()` 传哪一层就收哪一类：
///
/// ```
/// FlPageEvent                        全部页面切换
/// ├─ FlRouteChangeEvent              全部路由事件
/// │  ├─ FlPageRouteChangeEvent       普通页面（不含弹层）
/// │  └─ FlPopupRouteChangeEvent      dialog、bottom sheet 等弹层
/// └─ FlPageIndexChangeEvent          PageView / TabBarView / IndexedStack 换页
/// ```
///
/// 停留时长是另一族事件（[FlPageStayEvent]），**不在**本类之下：对本类做
/// `switch` 只需要列上面三种，`FlPageTracker.events` 里也不会出现停留事件。
/// 完整的层级见 [FlTrackEvent]。
///
/// ```dart
/// FlPageTracker.instance.events.listen((event) {
///   switch (event) {
///     case FlPageRouteChangeEvent():
///       // 普通页面的 push / pop / remove / replace
///     case FlPopupRouteChangeEvent():
///       // dialog / bottom sheet 的弹出与关闭
///     case FlPageIndexChangeEvent():
///       // event.fromIndex / event.toIndex / event.path
///   }
/// });
/// ```
sealed class FlPageEvent extends FlTrackEvent {
  const FlPageEvent();

  /// 离开的那个页面。没有可言时为 null（如栈里第一个路由的 push）。
  FlPageNode? get from;

  /// 进入（露出来）的那个页面。**没有任何页面因此露出来**时为 null，
  /// 见 [FlRouteChangeEvent.previousRevealed]。
  FlPageNode? get to;
}

/// 路由栈变化：push / pop / remove / replace。
///
/// 按 [route]（本次变化的主角）分成两种，订阅时可以只要其中一种：
///
/// - [FlPageRouteChangeEvent]：主角是普通页面；
/// - [FlPopupRouteChangeEvent]：主角是 dialog、bottom sheet、其他弹出菜单，或
///   不透明度为 false 的覆盖层（见 [FlRouteInfo.isPopup]）。
///
/// 两种都要就订阅本类。
sealed class FlRouteChangeEvent extends FlPageEvent {
  /// 构造一个路由变化事件，按 [route] 的类别自动得到
  /// [FlPageRouteChangeEvent] 或 [FlPopupRouteChangeEvent]。
  ///
  /// 库内部由 `FlRouteObserver` 创建；包外只在通过 `FlPageTracker.emit`
  /// 上报不走 `Navigator` 的弹层时才需要自己构造。
  factory FlRouteChangeEvent({
    required FlRouteAction action,
    required FlRouteInfo route,
    FlRouteInfo? previousRoute,
    bool previousRevealed = false,
    bool routeOnTop = true,
    Object? result,
  }) => route.isPopup
      ? FlPopupRouteChangeEvent._(
          action: action,
          route: route,
          previousRoute: previousRoute,
          previousRevealed: previousRevealed,
          routeOnTop: routeOnTop,
          result: result,
        )
      : FlPageRouteChangeEvent._(
          action: action,
          route: route,
          previousRoute: previousRoute,
          previousRevealed: previousRevealed,
          routeOnTop: routeOnTop,
          result: result,
        );

  const FlRouteChangeEvent._({
    required this.action,
    required this.route,
    this.previousRoute,
    this.previousRevealed = false,
    this.routeOnTop = true,
    this.result,
  });

  /// 本次变化的主角是不是弹层，即本事件是不是 [FlPopupRouteChangeEvent]。
  bool get isPopup => route.isPopup;

  /// 发生了哪种变化。
  final FlRouteAction action;

  /// 本次变化的主角：被 push 进来的、被 pop / remove 掉的，
  /// 或 replace 时**新换上来**的那个路由。
  final FlRouteInfo route;

  /// 另一方：push 时是被盖住的那个，pop / remove 时是栈中紧挨在下面的那个，
  /// replace 时是**被换掉**的那个。不存在时为 null。
  final FlRouteInfo? previousRoute;

  /// pop / remove 之后，[previousRoute] 是不是**真的**因此露了出来。
  ///
  /// `pushAndRemoveUntil` 逐个 remove 旧路由、或 `removeRoute` 移除栈中间的路由
  /// 时，它下面那个仍被别的路由盖着——这些情况为 false，此时 [to] 为 null。
  /// push / replace 不涉及「露出」，恒为 false。
  ///
  /// `popUntil` 是逐个 pop：每一条事件的 [to] 都是那一刻露出来的路由，
  /// 中间路过的那几个也会出现一次。
  final bool previousRevealed;

  /// push / replace 之后，[route] 是不是在栈顶（真的成了用户看到的那一页）。
  ///
  /// 几乎总是 true。false 只出现在 `Navigator.replace` /
  /// `replaceRouteBelow` 替换**栈中间**的路由时：新路由仍被上面的页面盖着，
  /// 此时 [to] 为 null。pop / remove 不涉及，恒为 true。
  final bool routeOnTop;

  /// 离开的那个路由带出来的**返回值**，即它的 `popped` future 完成时的值。
  ///
  /// | [action] | 离开的路由 | 返回值从哪来 |
  /// |---|---|---|
  /// | pop | [route] | `Navigator.pop(context, result)` 的 `result` |
  /// | remove | [route] | `Navigator.removeRoute(route, result)` 的 `result` |
  /// | replace | [previousRoute] | `pushReplacement(..., result: result)` 的 `result` |
  /// | push | 无 | 恒为 null |
  ///
  /// 没传返回值时是那个路由的 `Route.currentResult`（通常为 null）。`popUntil`、
  /// `pushAndRemoveUntil` 清掉的路由没有返回值，也是 null。
  ///
  /// dialog、bottom sheet 关闭时带回的值（如 `showDialog` 里
  /// `Navigator.pop(context, true)` 的 `true`）同样在这里。
  ///
  /// 与 `arguments` 一样可以是任意对象，未必能 JSON 编码，所以**不进入**
  /// [toMap] 与 [toString]，需要时自己读这个字段。
  final Object? result;

  @override
  FlRouteInfo? get from => switch (action) {
    FlRouteAction.push || FlRouteAction.replace => previousRoute,
    FlRouteAction.pop || FlRouteAction.remove => route,
  };

  @override
  FlRouteInfo? get to => switch (action) {
    FlRouteAction.push || FlRouteAction.replace => routeOnTop ? route : null,
    FlRouteAction.pop ||
    FlRouteAction.remove => previousRevealed ? previousRoute : null,
  };

  @override
  Map<String, Object?> toMap() => <String, Object?>{
    'type': 'route',
    'action': action.name,
    'popup': isPopup,
    'from': from?.toMap(),
    'to': to?.toMap(),
    'previousRevealed': previousRevealed,
  };

  @override
  String toString() =>
      '${isPopup ? 'FlPopupRouteChangeEvent' : 'FlPageRouteChangeEvent'}'
      '(${action.name}, from: $from, to: $to)';
}

/// 普通页面的路由变化：主角 [route] 不是弹层。
///
/// 只关心「页面」切换、不想被 dialog / bottom sheet 打扰时订阅它：
///
/// ```dart
/// FlPageTracker.instance.on<FlPageRouteChangeEvent>().listen(...);
/// ```
final class FlPageRouteChangeEvent extends FlRouteChangeEvent {
  const FlPageRouteChangeEvent._({
    required super.action,
    required super.route,
    super.previousRoute,
    super.previousRevealed,
    super.routeOnTop,
    super.result,
  }) : super._();
}

/// 弹层的路由变化：主角 [route] 是 dialog、bottom sheet、其他弹出菜单，
/// 或不透明度为 false 的覆盖层。
///
/// 弹出是 push，关闭是 pop：
///
/// ```dart
/// FlPageTracker.instance.on<FlPopupRouteChangeEvent>().listen((e) {
///   if (e.action == FlRouteAction.push) print('弹出 ${e.route.name}');
/// });
/// ```
final class FlPopupRouteChangeEvent extends FlRouteChangeEvent {
  const FlPopupRouteChangeEvent._({
    required super.action,
    required super.route,
    super.previousRoute,
    super.previousRevealed,
    super.routeOnTop,
    super.result,
  }) : super._();
}

/// `PageView` / `TabBarView` / `IndexedStack` 换了页。
///
/// 每层容器每次换页**只发一条**，与这一层有多少页、子页有没有混入
/// `FlPageLifecycleMixin` 都无关——只要用 `FlPageIndexScope` 包了就有。
/// 滚动型容器沿用「停稳才提交」：`animateToPage(0 → 4)` 只发一条 0 → 4。
final class FlPageIndexChangeEvent extends FlPageEvent {
  /// 构造一个换页事件。只由 `FlPageIndexScope` 创建，不属于公开 API——
  /// 换页事件由库根据真实的页码变化发出，包外不应伪造。
  @internal
  const FlPageIndexChangeEvent({
    required this.from,
    required this.to,
    required this.depth,
    required this.isParentVisible,
    required this.isRouteCurrent,
    this.route,
  });

  @override
  final FlIndexedPageInfo from;

  @override
  final FlIndexedPageInfo to;

  /// 这一层容器的嵌套深度，与 `FlPageLifecycleMixin.pageScopeDepth` 一致：
  /// 最外层为 0，每往里嵌一层加一。
  final int depth;

  /// 新页的标识，等于 `to.path`，如 `/home/trade`；旧页的是 `from.path`。
  String get path => to.path;

  /// 这一层容器所在的路由。不在任何路由中时为 null。
  final FlRouteInfo? route;

  /// 所有外层容器是不是都停在本容器所在的那一页（没有外层时恒为 true）。
  final bool isParentVisible;

  /// 所在路由是不是栈顶（[route] 为 null 时恒为 true）。
  ///
  /// 注意被 dialog / bottom sheet 盖住时这里也是 false，尽管页面仍然看得见。
  final bool isRouteCurrent;

  /// 这次换页是不是发生在用户正看着的地方：[isParentVisible] 且
  /// [isRouteCurrent]。被盖住的页面里自动轮播的 banner 会是 false。
  bool get isOnScreen => isParentVisible && isRouteCurrent;

  /// 换页前的下标。
  int get fromIndex => from.index;

  /// 换页后的下标。
  int get toIndex => to.index;

  /// 换页前那一页的名字。
  String get fromName => from.name;

  /// 换页后那一页的名字。
  String get toName => to.name;

  @override
  Map<String, Object?> toMap() => <String, Object?>{
    'type': 'pageIndex',
    'from': from.toMap(),
    'to': to.toMap(),
    'depth': depth,
    'path': path,
    'route': route?.toMap(),
    'isOnScreen': isOnScreen,
  };

  @override
  String toString() =>
      'FlPageIndexChangeEvent($path, '
      '$fromName($fromIndex) -> $toName($toIndex))';
}
