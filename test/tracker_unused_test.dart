import 'dart:async';

import 'package:flutter/material.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:fl_page_lifecycle/fl_page_lifecycle.dart';
import 'package:fl_page_lifecycle/src/tracker/fl_tracker_hooks.dart';

/// 生命周期代码不依赖 tracker 的契约：
///
/// - 没用过 `FlPageTracker` 的 App，生命周期那边的钩子一个都没挂，页面生命周期、
///   `pageName` / `pagePath` 照常，容器子页外面也不多包任何东西；
/// - `FlPageTracker` 第一次被用到时才接入。那之前已经在栈里的路由、已经挂载的
///   子页不会被跟踪（debug 下提示一次），之后的照常。
///
/// 两条按先后写在**同一个**用例里：tracker 是进程级单例，接入之后回不去，
/// 「没用过」只能在它被碰到之前验证；本文件其余地方不许出现 `FlPageTracker`。
void main() {
  testWidgets('没用过 tracker 时钩子都没挂；第一次用到才接入，之前的页面不被跟踪', (tester) async {
    final nav = GlobalKey<NavigatorState>();
    // IndexedStack：两页一开始就都挂载了，都赶在 tracker 接入之前。
    final index = ValueNotifier<int>(0);
    addTearDown(index.dispose);
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: nav,
        navigatorObservers: <NavigatorObserver>[FlRouteObserver()],
        onGenerateRoute: (settings) => MaterialPageRoute<void>(
          settings: settings.name == '/'
              ? const RouteSettings(name: '/home')
              : settings,
          builder: (_) => settings.name == '/'
              ? ValueListenableBuilder<int>(
                  valueListenable: index,
                  builder: (_, value, _) => IndexedStack(
                    index: value,
                    children: FlPageIndexScope.wrapChildren(
                      controller: index,
                      paths: const <String?>['/feed', '/mine'],
                      children: const <Widget>[_Probe('feed'), _Probe('mine')],
                    ),
                  ),
                )
              : Text('page ${settings.name}'),
        ),
      ),
    );
    await tester.pumpAndSettle();

    // ── 没用过 tracker ──
    expect(FlTrackerHooks.route, isNull);
    expect(FlTrackerHooks.indexPage, isNull);
    expect(FlTrackerHooks.routeNameResolver, isNull);
    expect(
      find.descendant(
        of: find.byType(FlPageIndexScope),
        matching: find.byType(Listener),
      ),
      findsNothing,
      reason: '没有钩子时子页外面不包按下监听',
    );

    final feed = tester.state<_ProbeState>(
      find.ancestor(of: find.text('feed'), matching: find.byType(_Probe)),
    );
    expect(
      feed.pagePath,
      '/home/feed',
      reason: '名字与 path 是 Scope 自己的，不靠 tracker',
    );
    expect(feed.log, contains('start'));

    unawaited(nav.currentState!.pushNamed('/detail'));
    await tester.pumpAndSettle();
    expect(feed.log.last, 'stop', reason: '页面生命周期照常');
    nav.currentState!.pop();
    await tester.pumpAndSettle();
    expect(feed.log.last, 'start');

    // ── 第一次用到 tracker ──
    final printed = <String>[];
    final originalPrint = debugPrint;
    debugPrint = (String? message, {int? wrapWidth}) =>
        printed.add(message ?? '');
    addTearDown(() => debugPrint = originalPrint);

    final events = <FlTrackEvent>[];
    final subscription = FlPageTracker.instance.on<FlTrackEvent>().listen(
      events.add,
    );
    addTearDown(() => unawaited(subscription.cancel()));
    debugPrint = originalPrint;

    expect(printed.join(), contains('runApp 之前'), reason: '接入晚了要提示');
    expect(FlTrackerHooks.route, isNotNull);
    expect(FlTrackerHooks.indexPage, isNotNull);

    // 接入之前就挂载的子页：换页事件、停留都不发，生命周期不受影响。
    index.value = 1;
    await tester.pumpAndSettle();
    expect(events, isEmpty);
    expect(feed.log.last, 'stop');

    // 接入之后进栈的路由照常上报。
    unawaited(nav.currentState!.pushNamed('/detail'));
    await tester.pumpAndSettle();
    final push = events.whereType<FlRouteChangeEvent>().single;
    expect(push.from?.path, '/home');
    expect(push.to?.path, '/detail');

    events.clear();
    nav.currentState!.pop();
    await tester.pumpAndSettle();
    expect(events.whereType<FlRouteChangeEvent>().single.to?.path, '/home');
    expect(
      events.whereType<FlRouteStayEvent>().single.route.path,
      '/detail',
      reason: '接入之后进栈的页面有停留时长',
    );
  });
}

class _Probe extends StatefulWidget {
  const _Probe(this.tag);

  final String tag;

  @override
  State<_Probe> createState() => _ProbeState();
}

class _ProbeState extends State<_Probe> with FlPageLifecycleMixin<_Probe> {
  final List<String> log = <String>[];

  @override
  bool get observePageIndex => true;

  @override
  void onPageStart() => log.add('start');

  @override
  void onPageStop() => log.add('stop');

  @override
  Widget build(BuildContext context) => Text(widget.tag);
}
