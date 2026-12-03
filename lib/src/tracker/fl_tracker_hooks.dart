import 'package:flutter/widgets.dart';
import 'package:meta/meta.dart';

// tracker 接到生命周期代码上的**契约**：几个钩子接口，加一个放钩子的挂载点
// [FlTrackerHooks]。
//
// 页面生命周期（路由观察者、页码容器 Scope、页面 mixin）是本库的本职，统一
// 上报（`FlPageTracker`：切换事件、停留时长）是附加功能。生命周期代码从
// tracker 目录里**只 import 这一个文件**：它只认这里的接口，在几个生命周期点上
// 调一下挂在 [FlTrackerHooks] 上的钩子，没人挂就什么都不做。本文件自己不
// import tracker 的任何实现，所以生命周期代码看不到、也碰不到它们。
//
// 钩子由 tracker 在 `FlPageTracker` 第一次被访问时挂上。在那之前已经在栈里的
// 路由、已经挂载的子页不会被 tracker 记录（debug 下会提示一次，见
// [FlTrackerHooks.debugNoteMissed]）；不用 tracker 的 App 没有任何开销。
//
// 本文件不导出，不属于公开 API。

/// 生命周期代码调用 tracker 的**唯一**入口：钩子都挂在这个类上。
///
/// 全是静态成员，不实例化。生命周期那边只读（`FlTrackerHooks.route?.didPush`），
/// 只有 `FlPageTracker` 往上写。
@internal
abstract final class FlTrackerHooks {
  /// 路由栈变化的钩子，没挂为 null。
  static FlRouteHook? route;

  /// 给一个刚挂载的 Scope 页创建钩子的工厂，没挂为 null。
  static FlIndexPageHook Function(FlIndexPageHost host)? indexPage;

  /// 路由没有 `RouteSettings.name` 时的兜底取名，没挂为 null。
  ///
  /// 转给 `FlPageTracker.routeNameResolver`；可能调到外部代码，调用方自己隔离
  /// 异常。
  static String? Function(Route<dynamic> route)? routeNameResolver;

  /// [route] 的名字：`RouteSettings.name`，没有时问 [routeNameResolver]。
  ///
  /// 页面的 `pageName` / `pagePath` 与 tracker 事件里的路由名都取自这里，口径
  /// 一致。
  static String? routeNameOf(Route<dynamic> route) =>
      route.settings.name ?? routeNameResolver?.call(route);

  /// 仅 debug：钩子还没挂上时，生命周期代码已经处理过路由或子页了。
  ///
  /// `FlPageTracker` 挂钩子时据此提示一次「挂晚了，之前的页面不会被跟踪」。
  static bool debugMissed = false;

  /// 记一笔「这次没有钩子可调」，只放在 `assert` 里调，release 下不存在。
  static bool debugNoteMissed() {
    debugMissed = true;
    return true;
  }
}

/// 路由栈变化的钩子：`FlRouteObserver` 在每个回调里做完生命周期分发**之后**
/// 调一次。实现方自己隔离异常，不能把异常漏进 `Navigator` 的通知流程。
@internal
abstract interface class FlRouteHook {
  /// [route] 进了栈，[previousRoute] 是它正下方那个（被盖住的）。
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute);

  /// [route] 被 pop；[revealed] 表示 [previousRoute] 是不是真的因此露了出来。
  void didPop(
    Route<dynamic> route,
    Route<dynamic>? previousRoute, {
    required bool revealed,
  });

  /// [route] 被 remove；[revealed] 同 [didPop]。
  void didRemove(
    Route<dynamic> route,
    Route<dynamic>? previousRoute, {
    required bool revealed,
  });

  /// [oldRoute] 被换成 [newRoute]。
  void didReplace(Route<dynamic>? newRoute, Route<dynamic>? oldRoute);
}

/// 页码容器里的一页（一个 `FlPageIndexScope`）给钩子看的**只读**信息。
///
/// 钩子只能通过它取值，改不了 Scope 的任何状态。
@internal
abstract interface class FlIndexPageHost {
  /// 本层的页码来源。
  Listenable get controller;

  /// 本页在本层中的下标。
  int get pageIndex;

  /// 本页显式给的 path，没给为 null。
  String? get path;

  /// 本页显式给的名字，没给为 null。
  String? get name;

  /// 自定义的容器名，没给为 null。
  String? get containerName;

  /// 整层的名字表（`wrapChildren(names:)` / `wrapItemBuilder(nameBuilder:)`），
  /// 自行构造的 Scope 没有。可能是外部代码。
  String? Function(int index)? get nameTable;

  /// 整层的 path 表，同 [nameTable]。
  String? Function(int index)? get pathTable;

  /// 本页生效的名字：显式给的，或默认名字。
  String get pageName;

  /// 本页的 path：所在页面的路由 path 拼上一路的子页 path。
  String get pagePath;

  /// 本页所在容器的 path（[pagePath] 去掉本页自己那一段）。
  String? get basePath;

  /// 本层第 [pageIndex] 页的默认名字（`容器类型_页码`）。
  String defaultNameOf(int pageIndex, {String? containerName});

  /// 嵌套深度，最外层为 0。
  int get depth;

  /// 所在路由。
  ModalRoute<dynamic>? get route;

  /// 本页当前是不是所在容器里显示着的那一页（外层也停在它这一支上）。
  bool get isVisible;

  /// 外层容器是不是停在本层这一支上，最外层恒为 true。
  bool get isParentVisible;

  /// [isVisible] 变化时通知。
  Listenable get visibility;

  /// 本层已经提交的页码，还没确定过为 -1。
  int get committedIndex;
}

/// 页码容器里一页的钩子，每个 `FlPageIndexScope` 一个，由
/// [FlTrackerHooks.indexPage] 在 Scope 挂载时创建。实现方自己隔离异常。
@internal
abstract interface class FlIndexPageHook {
  /// 依赖变化处理完了：所在路由换了时可见性未必变，需要重新判定的在这里做。
  void refresh();

  /// 本页的名字、path、容器名、页码或控制器变了。[oldController] /
  /// [oldPageIndex] 是变之前的值，[oldCommittedIndex] 是旧控制器那一层已经
  /// 提交的页码。
  void didUpdate({
    required Listenable oldController,
    required int oldPageIndex,
    required int oldCommittedIndex,
  });

  /// 本层刚提交了一次换页，由让提交生效的那一个 Scope 调，每次换页恰好一次。
  /// [previousIndex] 为 -1 表示这是本层第一次确定页码。
  void didCommit({required int previousIndex, required int index});

  /// 一次按下落在了本页的内容上。
  void didPointerDown(PointerDownEvent event);

  /// Scope 销毁，在它释放别的东西**之前**调。[switchedAway] 判断本页是不是
  /// 因为被切走才销毁。
  void dispose({required bool Function() switchedAway});
}
