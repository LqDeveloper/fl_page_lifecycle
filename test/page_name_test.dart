import 'package:flutter/material.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:fl_page_lifecycle/fl_page_lifecycle.dart';

/// `pageName` / `pagePath` 的契约：普通路由页与容器子页是同一个模型。
///
/// - `pagePath` 从路由 path 开始，每进一层容器拼一段（给了 path 用 path，没给用名字）；
/// - 与 `observePageIndex` 无关，不开也能读到；
/// - tab 内独立路由栈里的页面，名字是它自己的路由名。
void main() {
  tearDown(FlPageTracker.instance.debugResetResolvers);

  Widget app(Widget home, {String name = '/home'}) => MaterialApp(
    navigatorObservers: <NavigatorObserver>[FlRouteObserver()],
    onGenerateRoute: (settings) => MaterialPageRoute<void>(
      settings: RouteSettings(name: name),
      builder: (_) => home,
    ),
  );

  testWidgets('普通路由页：pageName 是路由名，pagePath 也只有这一段', (tester) async {
    await tester.pumpWidget(app(const _Probe('page')));
    final state = tester.state<_ProbeState>(find.byType(_Probe));

    expect(state.pageName, '/home');
    expect(state.pagePath, '/home');
    expect(state.isInPageScope, isFalse);
  });

  testWidgets('普通路由页没有名字：问 routeNameResolver，与事件口径一致', (tester) async {
    FlPageTracker.instance.routeNameResolver = (_) => 'resolved';
    await tester.pumpWidget(
      MaterialApp(
        navigatorObservers: <NavigatorObserver>[FlRouteObserver()],
        onGenerateRoute: (_) =>
            MaterialPageRoute<void>(builder: (_) => const _Probe('page')),
      ),
    );
    final state = tester.state<_ProbeState>(find.byType(_Probe));

    expect(state.routeName, isNull, reason: 'routeName 仍是 RouteSettings.name');
    expect(state.pageName, 'resolved');
    expect(state.pagePath, 'resolved');
  });

  testWidgets('容器子页：不开 observePageIndex 也能读到名字与页码', (tester) async {
    final index = ValueNotifier<int>(1);
    addTearDown(index.dispose);
    await tester.pumpWidget(
      app(
        IndexedStack(
          index: 1,
          children: FlPageIndexScope.wrapChildren(
            controller: index,
            names: const <String?>['feed', null],
            children: const <Widget>[_Probe('a'), _Probe('b')],
          ),
        ),
      ),
    );
    final states = tester
        .stateList<_ProbeState>(find.byType(_Probe, skipOffstage: false))
        .toList();
    final a = states.firstWhere((s) => s.widget.tag == 'a');
    final b = states.firstWhere((s) => s.widget.tag == 'b');

    expect(a.observePageIndex, isFalse);
    expect(a.pageName, 'feed');
    expect(a.pagePath, '/home/feed');
    expect(a.isInPageScope, isTrue);
    expect(a.pageIndex, 0);
    expect(b.pageName, 'IndexedStack_1', reason: '没起名用默认名，不带路由名');
    expect(b.pagePath, '/home/IndexedStack_1');
    expect(b.currentPageIndex, 1);

    index.value = 0;
    await tester.pump();
    expect(b.currentPageIndex, 0, reason: '只读模式下读的是 Scope 当前的快照');
  });

  testWidgets('不开 observePageIndex 时可见性仍按路由走，不受页码影响', (tester) async {
    final index = ValueNotifier<int>(0);
    addTearDown(index.dispose);
    await tester.pumpWidget(
      app(
        IndexedStack(
          children: FlPageIndexScope.wrapChildren(
            controller: index,
            children: const <Widget>[_Probe('a'), _Probe('b')],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final states = tester
        .stateList<_ProbeState>(find.byType(_Probe, skipOffstage: false))
        .toList();

    expect(
      states.every((s) => s.isPageAppeared),
      isTrue,
      reason: '读名字不等于按页码驱动：两页都按普通页面首帧 start',
    );
  });

  testWidgets('子页内部更深处的 Widget：读到的是所在那一页的名字', (tester) async {
    final index = ValueNotifier<int>(0);
    addTearDown(index.dispose);
    await tester.pumpWidget(
      app(
        IndexedStack(
          children: FlPageIndexScope.wrapChildren(
            controller: index,
            names: const <String?>['feed'],
            children: const <Widget>[
              Column(children: <Widget>[Text('x'), _Probe('deep')]),
            ],
          ),
        ),
      ),
    );
    final state = tester.state<_ProbeState>(find.byType(_Probe));

    expect(state.pageName, 'feed');
    expect(state.pagePath, '/home/feed');
  });

  testWidgets('tab 内独立路由栈：栈里的页面名字是自己的路由名，接在 tab 名后面', (tester) async {
    final index = ValueNotifier<int>(0);
    final inner = GlobalKey<NavigatorState>();
    addTearDown(index.dispose);
    await tester.pumpWidget(
      app(
        IndexedStack(
          children: FlPageIndexScope.wrapChildren(
            controller: index,
            names: const <String?>['feed'],
            children: <Widget>[
              Navigator(
                key: inner,
                observers: <NavigatorObserver>[FlRouteObserverProxy()],
                onGenerateRoute: (settings) => MaterialPageRoute<void>(
                  settings: RouteSettings(name: settings.name),
                  builder: (_) => _Probe(settings.name!),
                ),
              ),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    final root = tester.state<_ProbeState>(find.byType(_Probe));
    expect(root.pageName, '/');
    expect(root.pagePath, '/home/feed');

    inner.currentState!.pushNamed('/feed/detail');
    await tester.pumpAndSettle();
    final detail = tester.state<_ProbeState>(
      find.byWidgetPredicate((w) => w is _Probe && w.tag == '/feed/detail'),
    );
    expect(detail.pageName, '/feed/detail');
    expect(detail.pagePath, '/home/feed/feed/detail');

    // 栈里没起名的页面：pagePath 为 null，不借用外层 tab 的 path。
    inner.currentState!.push(
      MaterialPageRoute<void>(builder: (_) => const _Probe('unnamed')),
    );
    await tester.pumpAndSettle();
    final unnamed = tester.state<_ProbeState>(
      find.byWidgetPredicate((w) => w is _Probe && w.tag == 'unnamed'),
    );
    expect(unnamed.pageName, isNull);
    expect(unnamed.pagePath, isNull);
  });

  testWidgets('嵌套容器在同一路由里：路由名只出现一次', (tester) async {
    final outer = ValueNotifier<int>(0);
    final innerIndex = ValueNotifier<int>(0);
    addTearDown(outer.dispose);
    addTearDown(innerIndex.dispose);
    await tester.pumpWidget(
      app(
        IndexedStack(
          children: FlPageIndexScope.wrapChildren(
            controller: outer,
            names: const <String?>['home'],
            children: <Widget>[
              IndexedStack(
                children: FlPageIndexScope.wrapChildren(
                  controller: innerIndex,
                  names: const <String?>['hot'],
                  children: const <Widget>[_Probe('hot')],
                ),
              ),
            ],
          ),
        ),
        name: '/main',
      ),
    );
    final state = tester.state<_ProbeState>(find.byType(_Probe));

    expect(state.pageName, 'hot');
    expect(state.pagePath, '/main/home/hot');
    expect(state.pageScopeDepth, 1);
  });
}

class _Probe extends StatefulWidget {
  const _Probe(this.tag);

  final String tag;

  @override
  State<_Probe> createState() => _ProbeState();
}

class _ProbeState extends State<_Probe> with FlPageLifecycleMixin<_Probe> {
  @override
  Widget build(BuildContext context) => Text(widget.tag);
}
