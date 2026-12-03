part of 'fl_page_index_scope.dart';

// 一个 Scope 页**自己**的名字与 path（`pageName` / `pagePath` 的来源），以及
// 它交给钩子看的只读视图。
//
// 这里没有任何上报逻辑：换页事件、停留时长、「导航从哪个子页发起」都在
// tracker 目录里，经 `fl_tracker_hooks.dart` 的钩子接进来；本文件与 Scope 的
// State 只认那一个契约文件，不 import tracker 的任何实现。

/// 一个 Scope 页的名字与 path。同时是这一页的 [FlIndexPageHost]：钩子只能经它
/// **读** State 的路由、深度、可见性，改不了任何东西。
final class _FlScopePage implements FlIndexPageHost {
  _FlScopePage(this._state);

  final _FlPageIndexScopeState _state;

  FlPageIndexScope get _widget => _state.widget;

  /// 按控制器类型推断容器名：`PageController` → `PageView`，
  /// `TabController` → `TabBarView`，其余（`ValueListenable<int>`）→
  /// `IndexedStack`。
  static String _defaultContainerNameOf(Listenable controller) {
    if (controller is TabController) {
      return 'TabBarView';
    }
    if (controller is PageController) {
      return 'PageView';
    }
    return 'IndexedStack';
  }

  /// 没有显式起名的页的默认名字：`容器类型_页码`，如 `TabBarView_1`。
  ///
  /// 不带路由名：路由的 path 是 `pagePath`、换页事件的 `path` 的开头，
  /// 再写进名字里就重复了。`containerName` 不给时取 [_defaultContainerNameOf]。
  static String _defaultPageNameOf(
    Listenable controller,
    int pageIndex, {
    String? containerName,
  }) => '${containerName ?? _defaultContainerNameOf(controller)}_$pageIndex';

  /// 所在路由的名字，算 path 用。路由自带的名字读一次字段而已；兜底取名
  /// （[FlTrackerHooks.routeNameResolver]）是外部代码，只在换了路由对象时才问一次。
  String? _routeName;

  /// [_routeName] 是对哪个路由算的。
  ModalRoute<dynamic>? _namedRoute;

  String? _basePath;

  String _pagePath = '';

  /// 依赖变化、State 刚拿到新的所在路由与父层之后调，在页码提交**之前**：
  /// 提交时钩子要用到这里算好的 path。
  void didChangeRoute(
    FlPageIndexScopeData? parentData,
    ModalRoute<dynamic>? route,
  ) {
    final settingsName = route?.settings.name;
    if (route == null || settingsName != null) {
      _routeName = settingsName;
    } else if (!identical(route, _namedRoute)) {
      // 外部代码抛异常时按没有名字处理（异常照常上报），不能让它打断
      // `didChangeDependencies`。
      _routeName = null;
      FlLifecycleGuard.run(() {
        _routeName = FlTrackerHooks.routeNameOf(route);
      }, context: '解析路由名字时（routeNameResolver）');
    }
    _namedRoute = route;
    // 路由的 path 只在本层是最外层、或与父层不在同一个路由里（tab 内独立
    // 路由栈）时才拼进来。
    final needsRouteSegment =
        parentData == null || !identical(parentData.route, route);
    _basePath = needsRouteSegment
        ? FlPath.join(parentData?.path, FlPath.ofRoute(_routeName))
        : parentData.path;
    didChangeSegment();
  }

  /// 本页自己那一段（path / 名字 / 页码）变了，父层与路由没变。
  void didChangeSegment() {
    _pagePath = FlPath.join(_basePath, _widget.path ?? pageName) ?? '';
  }

  /// [pageName] 是不是默认名字。
  bool get isDefaultName => _widget.pageName == null;

  // ── FlIndexPageHost ─────────────────────────────────────────────────

  @override
  Listenable get controller => _widget.controller;

  @override
  int get pageIndex => _widget.pageIndex;

  @override
  String? get path => _widget.path;

  @override
  String? get name => _widget.pageName;

  @override
  String? get containerName => _widget.containerName;

  @override
  String? Function(int index)? get nameTable => _widget._nameTable;

  @override
  String? Function(int index)? get pathTable => _widget._pathTable;

  @override
  String get pageName =>
      _widget.pageName ??
      defaultNameOf(_widget.pageIndex, containerName: _widget.containerName);

  @override
  String get pagePath => _pagePath;

  @override
  String? get basePath => _basePath;

  @override
  String defaultNameOf(int pageIndex, {String? containerName}) =>
      _defaultPageNameOf(
        _widget.controller,
        pageIndex,
        containerName: containerName,
      );

  @override
  int get depth => _state._depth;

  @override
  ModalRoute<dynamic>? get route => _state._route;

  @override
  bool get isVisible => _state._visibility.value.visible;

  @override
  bool get isParentVisible => _state._parent?.value.visible ?? true;

  @override
  Listenable get visibility => _state._visibility;

  @override
  int get committedIndex => _layerOf(_widget.controller).index;
}
