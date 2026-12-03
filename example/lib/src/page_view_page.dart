import 'dart:async';

import 'package:fl_page_lifecycle/fl_page_lifecycle.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import 'widgets/demo_scaffold.dart';
import 'widgets/demo_theme.dart';
import 'widgets/lifecycle_log.dart';

/// PageView 场景：三个子页各自混入 `FlPageLifecycleMixin`，
/// 由 `FlPageIndexScope` 下发页码与控制器来驱动可见性。
class PageViewPage extends StatefulWidget {
  const PageViewPage({super.key});

  @override
  State<PageViewPage> createState() => _PageViewPageState();
}

class _PageViewPageState extends State<PageViewPage> {
  final _controller = PageController();

  int _index = 0;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  /// 点击底部导航切页。
  ///
  /// `jumpToPage` / `animateToPage` 均可：子页的生命周期由 [FlPageIndexScope]
  /// 下发的 `PageController` 驱动，两种切法都会通知到监听者。
  void _onTapItem(int index) {
    if (index == _index) return;
    _controller.jumpToPage(index);
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: const DemoAppBar(
        title: 'PageView · TabBarView',
        doc: 'page_view_page',
      ),
      body: PageView(
        controller: _controller,
        physics: const NeverScrollableScrollPhysics(),
        onPageChanged: (index) => setState(() => _index = index),
        // 包一层 Scope，页码自动下发，子页无需再声明 pageIndex。
        children: FlPageIndexScope.wrapChildren(
          controller: _controller,
          // 每一页的 path：FlPageTracker 的事件里拼成 /PageViewPage/one。
          paths: const ['/one', '/two', '/three'],
          children: const [PageOne(), PageTwo(), PageThree()],
        ),
      ),
      bottomNavigationBar: DemoNavigationBar(
        selectedIndex: _index,
        onDestinationSelected: _onTapItem,
        destinations: const [
          NavigationDestination(
            icon: Icon(CupertinoIcons.square),
            selectedIcon: Icon(CupertinoIcons.square_fill),
            label: 'PageOne',
          ),
          NavigationDestination(
            icon: Icon(CupertinoIcons.square_on_square),
            selectedIcon: Icon(CupertinoIcons.square_fill_on_square_fill),
            label: 'PageTwo',
          ),
          NavigationDestination(
            icon: Icon(CupertinoIcons.square_grid_2x2),
            selectedIcon: Icon(CupertinoIcons.square_grid_2x2_fill),
            label: 'TabBarView',
          ),
        ],
      ),
    );
  }
}

/// 最朴素的一页：只看翻页时 start / stop 怎么走。
class PageOne extends StatefulWidget {
  const PageOne({super.key});

  @override
  State<PageOne> createState() => _PageOneState();
}

class _PageOneState extends State<PageOne>
    with FlPageLifecycleMixin, DemoLogMixin, AutomaticKeepAliveClientMixin {
  @override
  final log = LifecycleLogController(name: 'PageOne');

  @override
  Set<FlLifecycleState>? get loggedStates => visibilityStates;

  /// PageView 子页要按页码驱动可见性，所以显式打开。
  @override
  bool get observePageIndex => true;

  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return DemoScaffold(
      appBar: false,
      title: 'PageOne',
      hint: '首页一进来就 start，不用等滑动。点底部导航切页，看本页的 stop 与 start。',
      log: log,
    );
  }
}

/// 带弹窗与路由跳转的一页：验证「PageView 子页同样能收到路由事件」。
class PageTwo extends StatefulWidget {
  const PageTwo({super.key});

  @override
  State<PageTwo> createState() => _PageTwoState();
}

class _PageTwoState extends State<PageTwo>
    with FlPageLifecycleMixin, DemoLogMixin, AutomaticKeepAliveClientMixin {
  @override
  final log = LifecycleLogController(name: 'PageTwo');

  @override
  Set<FlLifecycleState>? get loggedStates => visibilityStates;

  @override
  bool get observePageIndex => true;

  @override
  bool get wantKeepAlive => true;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    return DemoScaffold(
      appBar: false,
      title: 'PageTwo',
      hint: '子页同时跟着页码和路由走：翻页 start / stop，弹窗与跳转照常生效。',
      log: log,
      actions: [
        DemoAction(
          icon: CupertinoIcons.chat_bubble,
          label: '弹窗',
          onTap: () => DemoOverlays.showAlert(context),
        ),
        DemoAction(
          icon: CupertinoIcons.arrow_down_to_line,
          label: 'BottomSheet',
          onTap: () => DemoOverlays.showSheet(context),
        ),
        DemoAction(
          icon: CupertinoIcons.arrow_up_right_square,
          label: '跳转',
          onTap: () => Navigator.of(context).pushNamed('/FlPageRouteMixin_two'),
        ),
      ],
    );
  }
}

/// 第三页内部再嵌一个 `TabBarView`，演示 `FlPageIndexScope` 对
/// `TabController` 的支持，以及嵌套时可见性按整条 Scope 链判定的行为。
class PageThree extends StatefulWidget {
  const PageThree({super.key});

  @override
  State<PageThree> createState() => _PageThreeState();
}

class _PageThreeState extends State<PageThree>
    with
        FlPageLifecycleMixin,
        DemoLogMixin,
        AutomaticKeepAliveClientMixin,
        SingleTickerProviderStateMixin {
  /// 外层 PageView 与内层 TabBarView 的事件记在同一份日志里，
  /// 用标签区分来源，方便观察两层可见性的联动。
  @override
  final log = LifecycleLogController(name: 'PageThree');

  @override
  Set<FlLifecycleState>? get loggedStates => visibilityStates;

  @override
  String get logTag => 'PageThree';

  @override
  bool get observePageIndex => true;

  late final _tabController = TabController(length: 2, vsync: this);

  /// 把 FlPageTracker 的切换事件也记进这一页的日志：看 from / to 的 path。
  /// 外层 PageView 是 /PageViewPage/three，内层 tab 接着拼 /tab_a、/tab_b。
  late final StreamSubscription<FlPageEvent> _trackerSub;

  @override
  void initState() {
    super.initState();
    _trackerSub = FlPageTracker.instance.events.listen((event) {
      log.log(
        'tracker',
        detail: '${event.from?.path} → ${event.to?.path}',
        tag: 'path',
      );
    });
  }

  @override
  bool get wantKeepAlive => true;

  @override
  void dispose() {
    unawaited(_trackerSub.cancel());
    _tabController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);

    return DemoScaffold(
      appBar: false,
      title: 'PageThree · TabBarView',
      hint:
          '外层 PageView 与内层 TabBarView 各包一层 Scope。切走本页时，'
          'PageThree 和当前的 Tab 一起 stop。',
      log: log,
      logTitle: '日志 · 外层页 + 内层 Tab',
      actions: [
        DemoAction(
          icon: CupertinoIcons.arrow_up_right_square,
          label: 'push 页面（看 tracker 的 from.path）',
          onTap: () => Navigator.of(context, rootNavigator: true).push(
            MaterialPageRoute<void>(
              settings: const RouteSettings(name: '/page_view/detail'),
              builder: (_) => const Scaffold(
                appBar: DemoAppBar(title: '/page_view/detail'),
                body: Center(child: Text('返回上一页查看日志')),
              ),
            ),
          ),
        ),
      ],
      extra: Column(
        children: [
          DemoSegmentedTabBar(
            controller: _tabController,
            tabs: const ['Tab A', 'Tab B'],
          ),
          const SizedBox(height: 10),
          Card(
            child: SizedBox(
              height: 52,
              child: TabBarView(
                controller: _tabController,
                children: FlPageIndexScope.wrapChildren(
                  controller: _tabController,
                  // 嵌套时一路拼下去：/PageViewPage/three/tab_a。
                  paths: const ['/tab_a', '/tab_b'],
                  children: [
                    _TabChild(tag: 'Tab A', log: log),
                    _TabChild(tag: 'Tab B', log: log),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// TabBarView 的一个子页，页码由内层 `FlPageIndexScope` 下发的
/// `TabController` 决定。
class _TabChild extends StatefulWidget {
  const _TabChild({required this.tag, required this.log});

  final String tag;
  final LifecycleLogController log;

  @override
  State<_TabChild> createState() => _TabChildState();
}

class _TabChildState extends State<_TabChild>
    with FlPageLifecycleMixin, DemoLogMixin, AutomaticKeepAliveClientMixin {
  @override
  LifecycleLogController get log => widget.log;

  @override
  String get logTag => widget.tag;

  @override
  Set<FlLifecycleState>? get loggedStates => visibilityStates;

  /// 内层 TabBarView 的子页同样要走页码判定。
  @override
  bool get observePageIndex => true;

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final theme = Theme.of(context);
    return Center(
      child: Text(
        '${widget.tag}   pageIndex $pageIndex · depth $pageScopeDepth',
        style: theme.textTheme.bodyMedium?.copyWith(
          color: theme.colorScheme.onSurfaceVariant,
        ),
      ),
    );
  }

  @override
  bool get wantKeepAlive => true;
}
