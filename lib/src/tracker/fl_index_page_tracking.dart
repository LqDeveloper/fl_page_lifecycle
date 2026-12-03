import 'package:flutter/widgets.dart';
import 'package:meta/meta.dart';

import '../lifecycle/fl_lifecycle_guard.dart';
import '../lifecycle/fl_path.dart';
import 'fl_change_outlet.dart';
import 'fl_navigation_source.dart';
import 'fl_page_event.dart';
import 'fl_page_stay_tracker.dart';
import 'fl_tracker_hooks.dart';

/// 一个容器子页（`FlPageIndexScope`）上**所有** tracker 相关的工作：换页事件、
/// 停留计时、把落在本页里的按下报给 [FlNavigationSource]。
///
/// 经 [FlIndexPageHook] 接到 Scope 上：Scope 只在几个生命周期点调钩子，不
/// import 本文件；这里只经 [FlIndexPageHost] **读** Scope 的状态。
@internal
final class FlIndexPageTracking implements FlIndexPageHook {
  /// 由 `FlPageTracker` 挂到 `FlTrackerHooks.indexPage` 上，Scope 挂载时调用。
  /// [_outlet] 是切换事件的出口，见 [FlChangeOutlet]。
  FlIndexPageTracking(this._host, this._outlet) {
    _register();
    _stay = FlPageStayTracker.instance.attachPage(
      isVisible: () => _host.isVisible,
      route: () => _host.route,
      build: _buildStayEvent,
    );
    // 不必摘：这个 Listenable 随 Scope 一起销毁。
    _host.visibility.addListener(_stay.refresh);
  }

  final FlIndexPageHost _host;

  final FlChangeOutlet _outlet;

  /// 本页停留时长的计时句柄。计时在 `FlPageStayTracker` 里，这里只负责在
  /// 可见性或所在路由变化时叫它重新判定，以及在停留结束时把事件拼出来。
  late final FlStayPageHandle _stay;

  void _register() {
    _FlPageNames.of(_host.controller).register(
      _host,
      _host.pageIndex,
      name: _host.name,
      path: _host.path,
      containerName: _host.containerName,
    );
  }

  /// 本页的一次停留结束了，把它拼成事件。
  ///
  /// 由 `FlPageStayTracker` 在异常隔离里调用：`routeNameResolver` /
  /// `routeKindResolver` 抛异常只丢掉这一条事件。
  FlPageStayEvent _buildStayEvent(
    DateTime startTime,
    Duration duration,
    FlPageStayEndReason reason,
  ) {
    final route = _host.route;
    return FlPageIndexStayEvent(
      page: FlIndexedPageInfo(
        name: _host.pageName,
        index: _host.pageIndex,
        isDefaultName: _host.name == null,
        path: _host.pagePath,
      ),
      depth: _host.depth,
      route: route == null ? null : _outlet.describeRoute(route),
      duration: duration,
      startTime: startTime,
      reason: reason,
    );
  }

  @override
  void refresh() => _stay.refresh();

  @override
  void didUpdate({
    required Listenable oldController,
    required int oldPageIndex,
    required int oldCommittedIndex,
  }) {
    FlLifecycleGuard.run(() {
      if (!identical(oldController, _host.controller) ||
          oldPageIndex != _host.pageIndex) {
        _FlPageNames.of(
          oldController,
        ).unregister(_host, oldPageIndex, currentIndex: oldCommittedIndex);
      }
      _register();
    }, context: '登记容器子页的名字时');
  }

  /// 把这次换页发到 `FlPageTracker` 上。
  ///
  /// 每次换页恰好一条，与本层有多少页无关；发事件的这个 Scope 未必是旧页或
  /// 新页，两端的名字都从 [_FlPageNames] 查。层上第一次确定页码（没有旧页码可言）
  /// 不发。可能在 `build` 期间被调到，但 `FlPageTracker.events` 是异步流，监听
  /// 回调不会落在这里。
  @override
  void didCommit({required int previousIndex, required int index}) {
    final names = _FlPageNames.of(_host.controller);
    final outlet = _outlet;
    if (previousIndex != -1 && outlet.wantsChangeEvents()) {
      // routeNameResolver / routeKindResolver 是外部代码，抛出的异常不能把
      // 紧接着的可见性提交带走。
      FlLifecycleGuard.run(() {
        final route = _host.route;
        outlet.emit(
          FlPageIndexChangeEvent(
            from: names.infoOf(previousIndex, _host),
            to: names.infoOf(index, _host),
            depth: _host.depth,
            route: route == null ? null : outlet.describeRoute(route),
            isParentVisible: _host.isParentVisible,
            isRouteCurrent: route?.isCurrent ?? true,
          ),
        );
      }, context: '构造换页事件时（routeNameResolver / routeKindResolver）');
    }
    names.releaseOrphan(currentIndex: index);
  }

  /// 一次按下落在了本页的内容上，报给 [FlNavigationSource]。
  ///
  /// 只有显式给了 path 或名字的页才报：两样都没给、只有默认名字的页（轮播
  /// banner 之类）不参与路由事件的 `path`。连同「此刻还在不在显示」一起报：
  /// 横滑切 tab 的那一下落在旧页里，导航时旧页已经不算了。
  @override
  void didPointerDown(PointerDownEvent event) {
    final route = _host.route;
    if (route == null || (_host.path == null && _host.name == null)) {
      return;
    }
    FlNavigationSource.instance.tapped(
      event.pointer,
      route,
      _host.pagePath,
      () => _host.isVisible,
    );
  }

  /// 拼事件时要读的名字、路由此刻都还在（Scope 在释放别的东西之前调这里）。
  @override
  void dispose({required bool Function() switchedAway}) {
    _stay.dispose(switchedAway: switchedAway);
    FlLifecycleGuard.run(
      () => _FlPageNames.of(
        _host.controller,
      ).unregister(_host, _host.pageIndex, currentIndex: _host.committedIndex),
      context: '注销容器子页的名字时',
    );
  }
}

/// 一层容器里各页显式给的名字与 path，按控制器区分，供换页事件查**别的页**。
///
/// 发换页事件的那个 Scope 往往既不是旧页也不是新页（谁先跑到提交谁发），它得
/// 能查到别的页叫什么。
final class _FlPageNames {
  /// 控制器 → 它那一层的名字。用 [Expando]：控制器被回收时条目跟着消失。
  static final Expando<_FlPageNames> _byController = Expando<_FlPageNames>(
    'fl_page_names',
  );

  /// [controller] 那一层的名字表，没有就建一张。
  static _FlPageNames of(Listenable controller) =>
      _byController[controller] ??= _FlPageNames();

  /// 显式给过名字或 path 的页：页码 → (登记者, 名字, path)。两样都没给的页不进
  /// 这张表，用到时现算默认值。
  ///
  /// 每条都记着是**哪个 Scope** 登记的：两个 Scope 页码相同时（两个容器共用
  /// 一个控制器、带 key 的 Scope 重排途中）各管各的，一个注销不会把另一个的
  /// 删掉。
  final Map<int, ({Object owner, String? name, String? path})> _entries =
      <int, ({Object owner, String? name, String? path})>{};

  /// 自定义的容器名（默认名字的前缀），没给时按控制器类型推断。
  String? _containerName;

  /// 已经销毁、但名字还得留着的那一页，见 [unregister]。
  int? _orphan;

  /// 某一页的 Scope 挂载 / 更新时登记它的名字与 path。
  void register(
    Object owner,
    int pageIndex, {
    String? name,
    String? path,
    String? containerName,
  }) {
    if (name != null || path != null) {
      _entries[pageIndex] = (owner: owner, name: name, path: path);
    } else if (identical(_entries[pageIndex]?.owner, owner)) {
      // 自己之前登记过、现在两样都不给了。别人登记的不动。
      _entries.remove(pageIndex);
    }
    if (containerName != null) {
      _containerName = containerName;
    }
    if (_orphan == pageIndex) {
      _orphan = null;
    }
  }

  /// 某一页的 Scope 销毁时注销，避免 `PageView.builder` 翻过的页越攒越多。
  ///
  /// 唯一的例外是**当前停着的那一页**（[currentIndex]）：`animateToPage(0 → 7)`
  /// 途中第 0 页会先被回收，停稳后发事件时还要用它的名字当 `from`。它的条目
  /// 留到下一次换页提交之后再清，见 [releaseOrphan]。
  void unregister(Object owner, int pageIndex, {required int currentIndex}) {
    if (!identical(_entries[pageIndex]?.owner, owner)) {
      // 这一条不是自己登记的（两样都没给过，或已被同页码的另一个 Scope 接手）。
      return;
    }
    if (pageIndex == currentIndex) {
      _orphan = pageIndex;
    } else {
      _entries.remove(pageIndex);
    }
  }

  /// 换页提交之后清掉留到现在的孤儿条目，见 [unregister]。
  void releaseOrphan({required int currentIndex}) {
    final orphan = _orphan;
    if (orphan != null && orphan != currentIndex) {
      _entries.remove(orphan);
    }
    _orphan = null;
  }

  /// 查 [table]（调用方的 `nameBuilder` / `pathBuilder` 或由列表包成的函数）。
  ///
  /// 可能是外部代码：抛异常时按没给处理（异常照常上报），不能让一次换页事件
  /// 因此丢掉。
  static String? _lookup(String? Function(int index)? table, int pageIndex) {
    if (table == null) {
      return null;
    }
    String? value;
    FlLifecycleGuard.run(() {
      value = table(pageIndex);
    }, context: '按名字表 / path 表取值时（nameBuilder / pathBuilder）');
    return value;
  }

  /// 给 [emitter] 所在容器的第 [pageIndex] 页拍一张快照。
  ///
  /// 名字与 path 都是先查发事件的那个 Scope（[emitter]）**自己的**表
  /// （`wrapChildren` 的列表、`wrapItemBuilder` 的 builder），它覆盖所在容器的
  /// 每一页，没构建过的页也查得到；再看已挂载的页登记的——登记只对自行构造、
  /// 没有表的 Scope 起作用。
  ///
  /// 表不存在这里、并且优先于登记：两个容器共用一个控制器时各有各的表，而登记
  /// 是后写覆盖的——由发事件的 Scope 带表进来，一条事件的两端就都出自它自己的
  /// 容器，容器的 path 也就是同一个。
  ///
  /// 名字没给时用默认名字（`容器类型_页码`）；path 没给时用名字当这一段，再拼到
  /// 容器的 path 后面。
  FlIndexedPageInfo infoOf(int pageIndex, FlIndexPageHost emitter) {
    final registered = _entries[pageIndex];
    final explicitName =
        _lookup(emitter.nameTable, pageIndex) ?? registered?.name;
    final name =
        explicitName ??
        emitter.defaultNameOf(pageIndex, containerName: _containerName);
    final segment =
        _lookup(emitter.pathTable, pageIndex) ?? registered?.path ?? name;
    return FlIndexedPageInfo(
      name: name,
      index: pageIndex,
      isDefaultName: explicitName == null,
      path: FlPath.join(emitter.basePath, segment) ?? '',
    );
  }
}
