part of 'fl_page_index_scope.dart';

/// 一层 [FlPageIndexScope] 向下推送的可见性快照。
///
/// [visible] 为 true 表示「从最外层到本层，每一层都停在本页」，宿主据此发出
/// `onPageStart` / `onPageResume`；为 false 则发出 `onPagePause` /
/// `onPageStop`。嵌套场景下外层滑走会一路推到最内层，无需任何向上遍历。
///
/// 与 [FlPageIndexScopeData] 一样是内部类型，导出时已 `hide`：包外唯一能拿到它的
/// 入口（`maybeOf`）本身就是 `@internal`，暴露一个取不到实例的类型只会
/// 让 API 文档变噪音。要在包外读可见性，用 `FlPageLifecycleMixin` 上的
/// `isPageAppeared` / `currentPageIndex` / `pageScopeDepth`。
@internal
@immutable
class FlPageIndexVisibility {
  /// 构造一份可见性快照。由 [FlPageIndexScope] 内部创建并向下推送，
  /// 使用方一般只读不建。
  const FlPageIndexVisibility({
    required this.visible,
    required this.currentIndex,
    required this.previousIndex,
    required this.generation,
    required this.depth,
  });

  /// 本层及其所有祖先层是否都停在宿主所在页。
  final bool visible;

  /// 本层当前展示的下标，尚不可用时为 -1。
  final int currentIndex;

  /// 本层上一次停在的下标，从未换过页时为 -1。
  ///
  /// 取自**层**而不是某一页：一次翻页里所有页读到的是同一对
  /// (previousIndex, currentIndex)，包括在这趟翻页途中才挂载、
  /// 自己从未见过旧页码的那些页，见 [_FlPageIndexLayer]。
  final int previousIndex;

  /// 本层换页的次数，每次 [currentIndex] 真的变化时加一。
  ///
  /// 用来区分「本层刚换了页」与「本页刚挂上来、第一次读到页码」——后者不该
  /// 补发一次早于它存在的变化。宿主侧的判据见
  /// `FlPageIndexDelegate._notifiedGeneration`。
  final int generation;

  /// 本层的嵌套深度，见 [FlPageIndexScope.depthOf]。
  final int depth;
}

/// [FlPageIndexScope] 实际下发给子树的 `InheritedWidget`。
///
/// 只承载「基本不变」的几样东西，因此 [updateShouldNotify] 极少为 true；
/// 频繁变化的可见性走 [visibility] 通知，不引起子树重建。
@internal
class FlPageIndexScopeData extends InheritedWidget {
  const FlPageIndexScopeData({
    super.key,
    required this.pageIndex,
    required this.pageName,
    required this.isDefaultName,
    required this.path,
    required this.route,
    required this.depth,
    required this.visibility,
    required super.child,
  });

  /// 子树所在页在本层中的下标。
  final int pageIndex;

  /// 子树所在页的名字，永远非空：`FlPageIndexScope.pageName`，
  /// 没给时是 `容器类型_页码`（如 `TabBarView_1`）。
  final String pageName;

  /// [pageName] 是不是自动生成的默认名字。
  final bool isDefaultName;

  /// 子树所在页的 path：所在页面的路由 path 拼上一路的子页 path，如
  /// `/home/trade`。
  ///
  /// 路由的 path 只在最外层、以及跨进另一个路由（tab 内独立路由栈）时拼进来；
  /// 这一页没给 path 时用 [pageName] 当它那一段。
  final String path;

  /// 这一层 Scope 所在的路由。宿主据此判断自己是不是就在这一页上，
  /// 还是在这一页里嵌套的另一个路由中。
  final ModalRoute<dynamic>? route;

  /// 本层的嵌套深度，最外层为 0，见 [FlPageIndexScope.depthOf]。
  final int depth;

  /// 本层向下推送的可见性，已合并所有祖先层的结果。
  final ValueListenable<FlPageIndexVisibility> visibility;

  @override
  bool updateShouldNotify(FlPageIndexScopeData oldWidget) =>
      pageIndex != oldWidget.pageIndex ||
      pageName != oldWidget.pageName ||
      isDefaultName != oldWidget.isDefaultName ||
      path != oldWidget.path ||
      !identical(route, oldWidget.route) ||
      depth != oldWidget.depth ||
      !identical(visibility, oldWidget.visibility);
}
