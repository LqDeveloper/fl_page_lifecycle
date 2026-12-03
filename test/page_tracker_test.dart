import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:fl_page_lifecycle/fl_page_lifecycle.dart';

/// `FlPageTracker` 的契约：路由变化与子页切换都从 `events` 这一条流出来，
/// 页面侧不需要混入任何东西。
void main() {
  late List<FlPageEvent> events;
  late StreamSubscription<FlPageEvent> subscription;

  setUp(() {
    events = <FlPageEvent>[];
    subscription = FlPageTracker.instance.events.listen(events.add);
  });

  tearDown(() {
    // 不 await：个别用例在 testWidgets 的 fake-async zone 里取消过它，
    // 在这里等那个 future 会永远等不到。
    unawaited(subscription.cancel());
    FlPageTracker.instance.debugResetResolvers();
  });

  List<FlRouteChangeEvent> routeEvents() =>
      events.whereType<FlRouteChangeEvent>().toList();
  List<FlPageIndexChangeEvent> indexEvents() =>
      events.whereType<FlPageIndexChangeEvent>().toList();

  Future<GlobalKey<NavigatorState>> pumpApp(
    WidgetTester tester, {
    Widget home = const Scaffold(body: Text('home')),
  }) async {
    final nav = GlobalKey<NavigatorState>();
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: nav,
        navigatorObservers: <NavigatorObserver>[FlRouteObserver()],
        onGenerateRoute: (settings) => MaterialPageRoute<void>(
          settings: settings,
          builder: (_) =>
              settings.name == '/' ? home : Text('page ${settings.name}'),
        ),
      ),
    );
    await tester.pumpAndSettle();
    events.clear();
    return nav;
  }

  group('路由事件', () {
    testWidgets('push / pop 普通页', (tester) async {
      final nav = await pumpApp(tester);

      unawaited(nav.currentState!.pushNamed('/detail', arguments: 42));
      await tester.pumpAndSettle();

      var event = routeEvents().single;
      expect(event.action, FlRouteAction.push);
      expect(event.from?.name, '/');
      expect(event.to?.name, '/detail');
      expect(event.to?.kind, FlPageKind.page);
      expect(event.to?.arguments, 42);
      expect(event.to?.isPopup, isFalse);

      events.clear();
      nav.currentState!.pop();
      await tester.pumpAndSettle();

      event = routeEvents().single;
      expect(event.action, FlRouteAction.pop);
      expect(event.from?.name, '/detail');
      expect(event.to?.name, '/');
      expect(event.previousRevealed, isTrue);
      expect(event.toMap()['action'], 'pop');
    });

    testWidgets('dialog 与 bottom sheet：名字取 routeSettings，kind 各自识别', (
      tester,
    ) async {
      final nav = await pumpApp(tester);
      final context = nav.currentContext!;

      unawaited(
        showDialog<void>(
          context: context,
          routeSettings: const RouteSettings(name: 'confirm'),
          builder: (_) => const AlertDialog(title: Text('dialog')),
        ),
      );
      await tester.pumpAndSettle();
      expect(routeEvents().single.to?.name, 'confirm');
      expect(routeEvents().single.to?.kind, FlPageKind.dialog);
      expect(routeEvents().single.to?.isPopup, isTrue);

      events.clear();
      nav.currentState!.pop();
      await tester.pumpAndSettle();
      expect(routeEvents().single.action, FlRouteAction.pop);
      expect(routeEvents().single.from?.kind, FlPageKind.dialog);
      expect(routeEvents().single.to?.name, '/');

      events.clear();
      unawaited(
        showModalBottomSheet<void>(
          context: context,
          routeSettings: const RouteSettings(name: 'share'),
          builder: (_) => const SizedBox(height: 100),
        ),
      );
      await tester.pumpAndSettle();
      expect(routeEvents().single.to?.name, 'share');
      expect(routeEvents().single.to?.kind, FlPageKind.bottomSheet);
    });

    testWidgets('非不透明路由是 overlay', (tester) async {
      final nav = await pumpApp(tester);
      unawaited(
        nav.currentState!.push(
          PageRouteBuilder<void>(
            opaque: false,
            pageBuilder: (_, _, _) => const Text('overlay'),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(routeEvents().single.to?.kind, FlPageKind.overlay);
    });

    testWidgets('没名字的路由问 routeNameResolver，kind 可被 routeKindResolver 覆盖', (
      tester,
    ) async {
      final nav = await pumpApp(tester);
      FlPageTracker.instance.routeNameResolver = (route) =>
          route is PopupRoute ? 'unnamed_popup' : null;
      FlPageTracker.instance.routeKindResolver = (route) =>
          route is DialogRoute ? FlPageKind.bottomSheet : null;

      unawaited(
        showDialog<void>(
          context: nav.currentContext!,
          builder: (_) => const AlertDialog(),
        ),
      );
      await tester.pumpAndSettle();

      final event = routeEvents().single;
      expect(event.to?.name, 'unnamed_popup');
      expect(event.to?.kind, FlPageKind.bottomSheet);
      // 有名字的不问 resolver，内置规则也照常兜底。
      expect(event.from?.name, '/');
      expect(event.from?.kind, FlPageKind.page);
    });

    testWidgets('resolver 抛异常不影响导航', (tester) async {
      final nav = await pumpApp(tester);
      FlPageTracker.instance.routeKindResolver = (_) => throw StateError('x');

      final errors = await _reportedErrors(() async {
        unawaited(nav.currentState!.pushNamed('/detail'));
        await tester.pumpAndSettle();
      });

      // 切换事件与被盖住那一页的停留事件各调一次 resolver，各报一次。
      expect(errors, <Matcher>[isStateError, isStateError]);
      expect(find.text('page /detail'), findsOneWidget);
      expect(routeEvents(), isEmpty);

      // 测试结束时框架会拆掉整棵树，还在计时的页面要各出一条停留事件，
      // 先把会抛的 resolver 换掉。
      FlPageTracker.instance.routeKindResolver = null;
    });

    testWidgets('pushReplacement 发 replace：from 旧页，to 新页', (tester) async {
      final nav = await pumpApp(tester);
      unawaited(nav.currentState!.pushNamed('/a'));
      await tester.pumpAndSettle();
      events.clear();

      unawaited(nav.currentState!.pushReplacementNamed('/b'));
      await tester.pumpAndSettle();

      final event = routeEvents().single;
      expect(event.action, FlRouteAction.replace);
      expect(event.from?.name, '/a');
      expect(event.to?.name, '/b');
    });

    testWidgets('toMap 不带 arguments，自定义对象参数也能直接 JSON 编码', (tester) async {
      final nav = await pumpApp(tester);
      unawaited(nav.currentState!.pushNamed('/detail', arguments: Object()));
      await tester.pumpAndSettle();

      final event = routeEvents().single;
      expect(event.to?.arguments, isNotNull, reason: '字段上仍然读得到');
      expect(() => jsonEncode(event.toMap()), returnsNormally);
    });

    testWidgets('Navigator.replace 换掉栈中间的路由：新路由没露出来，to 为 null', (tester) async {
      final nav = await pumpApp(tester);
      final middle = MaterialPageRoute<void>(
        settings: const RouteSettings(name: '/middle'),
        builder: (_) => const Text('middle'),
      );
      unawaited(nav.currentState!.push(middle));
      unawaited(nav.currentState!.pushNamed('/top'));
      await tester.pumpAndSettle();
      events.clear();

      nav.currentState!.replace(
        oldRoute: middle,
        newRoute: MaterialPageRoute<void>(
          settings: const RouteSettings(name: '/middle2'),
          builder: (_) => const Text('middle2'),
        ),
      );
      await tester.pumpAndSettle();

      final event = routeEvents().single;
      expect(event.action, FlRouteAction.replace);
      expect(event.route.name, '/middle2');
      expect(event.from?.name, '/middle');
      expect(event.routeOnTop, isFalse);
      expect(event.to, isNull);
    });

    testWidgets('pushAndRemoveUntil：被清掉的路由 to 为 null', (tester) async {
      final nav = await pumpApp(tester);
      unawaited(nav.currentState!.pushNamed('/a'));
      await tester.pumpAndSettle();
      events.clear();

      unawaited(
        nav.currentState!.pushNamedAndRemoveUntil('/b', (route) => false),
      );
      await tester.pumpAndSettle();

      final all = routeEvents();
      expect(all.first.action, FlRouteAction.push);
      expect(all.first.to?.name, '/b');
      final removes = all.skip(1).toList();
      expect(removes.map((e) => e.action), everyElement(FlRouteAction.remove));
      expect(removes.map((e) => e.from?.name).toSet(), <String>{'/', '/a'});
      expect(removes.map((e) => e.to), everyElement(isNull));
      expect(removes.map((e) => e.previousRevealed), everyElement(isFalse));
    });

    testWidgets('popUntil：逐个 pop，每一条的 to 都是当时露出来的那一页', (tester) async {
      final nav = await pumpApp(tester);
      unawaited(nav.currentState!.pushNamed('/a'));
      unawaited(nav.currentState!.pushNamed('/b'));
      await tester.pumpAndSettle();
      events.clear();

      nav.currentState!.popUntil((route) => route.isFirst);
      await tester.pumpAndSettle();

      final all = routeEvents();
      expect(all.map((e) => e.from?.name), <String>['/b', '/a']);
      expect(all.map((e) => e.to?.name), <String?>['/a', '/']);
    });

    testWidgets('嵌套 Navigator 经 proxy 也发事件', (tester) async {
      final inner = GlobalKey<NavigatorState>();
      await pumpApp(
        tester,
        home: Navigator(
          key: inner,
          observers: <NavigatorObserver>[FlRouteObserverProxy()],
          onGenerateRoute: (settings) => MaterialPageRoute<void>(
            settings: settings,
            builder: (_) => Text('inner ${settings.name}'),
          ),
        ),
      );

      unawaited(inner.currentState!.pushNamed('/inner-b'));
      await tester.pumpAndSettle();

      expect(routeEvents().single.to?.name, '/inner-b');
    });

    testWidgets('on<T>() 只给对应类型', (tester) async {
      final nav = await pumpApp(tester);
      final indexOnly = <FlPageIndexChangeEvent>[];
      final sub = FlPageTracker.instance.on<FlPageIndexChangeEvent>().listen(
        indexOnly.add,
      );
      addTearDown(sub.cancel);

      unawaited(nav.currentState!.pushNamed('/detail'));
      await tester.pumpAndSettle();

      expect(routeEvents(), hasLength(1));
      expect(indexOnly, isEmpty);
    });
  });

  group('路由事件的返回值 result', () {
    /// 路由类型用 `Object?`：`MaterialPageRoute<void>` 在 debug 下不接受非空返回值。
    Future<GlobalKey<NavigatorState>> pumpResultApp(WidgetTester tester) async {
      final nav = GlobalKey<NavigatorState>();
      await tester.pumpWidget(
        MaterialApp(
          navigatorKey: nav,
          navigatorObservers: <NavigatorObserver>[FlRouteObserver()],
          onGenerateRoute: (settings) => MaterialPageRoute<Object?>(
            settings: settings,
            builder: (_) => Scaffold(body: Text('page ${settings.name}')),
          ),
        ),
      );
      await tester.pumpAndSettle();
      events.clear();
      return nav;
    }

    Route<dynamic> topRoute(NavigatorState nav) {
      late Route<dynamic> top;
      nav.popUntil((route) {
        top = route;
        return true;
      });
      return top;
    }

    testWidgets('pop 带返回值：事件的 result 就是 pop 的参数；push 恒为 null', (tester) async {
      final nav = await pumpResultApp(tester);
      Object? awaited;
      unawaited(
        nav.currentState!
            .pushNamed<Object?>('/pick')
            .then((value) => awaited = value),
      );
      await tester.pumpAndSettle();
      expect(routeEvents().single.result, isNull);

      events.clear();
      final picked = <String, int>{'id': 7};
      nav.currentState!.pop(picked);
      await tester.pumpAndSettle();

      final event = routeEvents().single;
      expect(event.action, FlRouteAction.pop);
      expect(event.from?.name, '/pick');
      expect(event.result, same(picked));
      // 与调用方 await 到的是同一个对象。
      expect(awaited, same(picked));
    });

    testWidgets('pop 不带返回值：result 为 null', (tester) async {
      final nav = await pumpResultApp(tester);
      unawaited(nav.currentState!.pushNamed('/detail'));
      await tester.pumpAndSettle();
      events.clear();

      nav.currentState!.pop();
      await tester.pumpAndSettle();
      expect(routeEvents().single.result, isNull);
    });

    testWidgets('dialog 关闭时带回的值在弹层事件的 result 里', (tester) async {
      final nav = await pumpResultApp(tester);
      unawaited(
        showDialog<bool>(
          context: nav.currentContext!,
          routeSettings: const RouteSettings(name: 'confirm'),
          builder: (_) => const AlertDialog(content: Text('sure?')),
        ),
      );
      await tester.pumpAndSettle();
      events.clear();

      nav.currentState!.pop(true);
      await tester.pumpAndSettle();

      final event = routeEvents().single as FlPopupRouteChangeEvent;
      expect(event.route.name, 'confirm');
      expect(event.result, isTrue);
    });

    testWidgets('pushReplacement 的 result 给的是被换掉的那个路由', (tester) async {
      final nav = await pumpResultApp(tester);
      Object? oldResult;
      unawaited(
        nav.currentState!
            .pushNamed<Object?>('/step1')
            .then((value) => oldResult = value),
      );
      await tester.pumpAndSettle();
      events.clear();

      unawaited(
        nav.currentState!.pushReplacementNamed<Object?, Object?>(
          '/step2',
          result: 'from step1',
        ),
      );
      await tester.pumpAndSettle();

      final event = routeEvents().single;
      expect(event.action, FlRouteAction.replace);
      expect(event.previousRoute?.name, '/step1');
      expect(event.route.name, '/step2');
      expect(event.result, 'from step1');
      expect(oldResult, 'from step1');
    });

    testWidgets('removeRoute 的 result', (tester) async {
      final nav = await pumpResultApp(tester);
      unawaited(nav.currentState!.pushNamed('/a'));
      await tester.pumpAndSettle();
      final a = topRoute(nav.currentState!);
      unawaited(nav.currentState!.pushNamed('/b'));
      await tester.pumpAndSettle();
      events.clear();

      nav.currentState!.removeRoute(a, 'removed');
      await tester.pumpAndSettle();

      final event = routeEvents().single;
      expect(event.action, FlRouteAction.remove);
      expect(event.route.name, '/a');
      expect(event.result, 'removed');
    });

    testWidgets('popUntil 路过的路由没有返回值，事件顺序不变', (tester) async {
      final nav = await pumpResultApp(tester);
      for (final name in <String>['/a', '/b', '/c']) {
        unawaited(nav.currentState!.pushNamed(name));
        await tester.pumpAndSettle();
      }
      events.clear();

      nav.currentState!.popUntil((route) => route.isFirst);
      await tester.pumpAndSettle();

      expect(routeEvents().map((e) => (e.from?.name, e.result)), [
        ('/c', null),
        ('/b', null),
        ('/a', null),
      ]);
    });

    testWidgets('等返回值不打乱顺序：pop 的切换事件仍在它结束的停留之前', (tester) async {
      FlPageTracker.instance.debugResetStays();
      addTearDown(FlPageTracker.instance.debugResetStays);
      final all = <FlTrackEvent>[];
      final sub = FlPageTracker.instance.on<FlTrackEvent>().listen(all.add);
      addTearDown(sub.cancel);

      final nav = await pumpResultApp(tester);
      unawaited(nav.currentState!.pushNamed('/detail'));
      await tester.pumpAndSettle();
      all.clear();

      nav.currentState!.pop('done');
      await tester.pumpAndSettle();

      expect(all, hasLength(2));
      final change = all.first as FlRouteChangeEvent;
      expect(change.action, FlRouteAction.pop);
      expect(change.result, 'done');
      final stay = all.last as FlRouteStayEvent;
      expect(stay.route.name, '/detail');
      expect(stay.reason, FlPageStayEndReason.closed);
    });

    testWidgets('result 不进 toMap / toString：任意对象都不影响 JSON 编码', (tester) async {
      final nav = await pumpResultApp(tester);
      unawaited(nav.currentState!.pushNamed('/detail'));
      await tester.pumpAndSettle();
      events.clear();

      nav.currentState!.pop(Object());
      await tester.pumpAndSettle();

      final event = routeEvents().single;
      expect(event.result, isNotNull);
      expect(event.toMap().containsKey('result'), isFalse);
      expect(() => jsonEncode(event.toMap()), returnsNormally);
      expect(event.toString(), isNot(contains('Instance of')));
    });

    test('包外自己构造的事件也能带 result', () {
      final event = FlRouteChangeEvent(
        action: FlRouteAction.pop,
        route: const FlRouteInfo(kind: FlPageKind.dialog, name: 'smart'),
        result: 42,
      );
      expect(event, isA<FlPopupRouteChangeEvent>());
      expect(event.result, 42);
    });
  });

  group('路由事件的 path：带上发起导航的子页', () {
    // 「从哪个子页发起」按最近一次按下落在哪判断：用例里先点一下子页里的文字，
    // 再跳转，模拟点子页里的按钮。没给 paths 的容器用名字当这一段，没起名的
    // 子页不进路由事件。
    Future<void> tapText(WidgetTester tester, String text) async {
      await tester.tap(find.text(text));
      await tester.pump();
    }

    Widget tabs(
      TabController controller,
      List<String?> names, {
      List<Widget>? children,
    }) => TabBarView(
      controller: controller,
      children: FlPageIndexScope.wrapChildren(
        controller: controller,
        names: names,
        children:
            children ??
            <Widget>[for (var i = 0; i < names.length; i++) Text('t$i')],
      ),
    );

    TabController tabController(int length) {
      final controller = TabController(
        length: length,
        vsync: const TestVSync(),
      );
      addTearDown(controller.dispose);
      return controller;
    }

    testWidgets('没给 path 只起了名：从第三个 tab push 出去，名字当子 path', (tester) async {
      final controller = tabController(3);
      final nav = await pumpApp(
        tester,
        home: tabs(controller, const <String?>[
          'home_tab',
          'mine',
          'trade_tab',
        ]),
      );
      controller.animateTo(2);
      await tester.pumpAndSettle();
      await tapText(tester, 't2');
      events.clear();

      unawaited(nav.currentState!.pushNamed('/detail'));
      await tester.pumpAndSettle();

      final push = routeEvents().single;
      expect(push.from?.name, '/', reason: 'name 仍是路由名，不受影响');
      expect(push.from?.path, '/trade_tab');
      expect(push.to?.path, '/detail');
      expect(
        (push.toMap()['from']! as Map<String, Object?>)['path'],
        '/trade_tab',
      );
      expect(jsonEncode(push.toMap()), contains('trade_tab'));

      events.clear();
      nav.currentState!.pop();
      await tester.pumpAndSettle();

      final pop = routeEvents().single;
      expect(pop.from?.path, '/detail');
      expect(pop.to?.path, '/trade_tab');
    });

    testWidgets('嵌套 tab：从内层子页发起，补到最深一层', (tester) async {
      final outer = tabController(2);
      final inner = tabController(2);
      final nav = await pumpApp(
        tester,
        home: tabs(
          outer,
          const <String?>['home_tab', 'trade_tab'],
          children: <Widget>[
            const Text('home'),
            tabs(inner, const <String?>['spot', 'futures']),
          ],
        ),
      );
      outer.animateTo(1);
      await tester.pumpAndSettle();
      inner.animateTo(1);
      await tester.pumpAndSettle();
      await tapText(tester, 't1');
      events.clear();

      unawaited(nav.currentState!.pushNamed('/detail'));
      await tester.pumpAndSettle();

      expect(routeEvents().single.from?.path, '/trade_tab/futures');
    });

    testWidgets('嵌套 tab：点过的内层页被滑走了，退到外层那个子页', (tester) async {
      final outer = tabController(2);
      final inner = tabController(2);
      final nav = await pumpApp(
        tester,
        home: tabs(
          outer,
          const <String?>['home_tab', 'trade_tab'],
          children: <Widget>[
            const Text('home'),
            tabs(inner, const <String?>['spot', 'futures']),
          ],
        ),
      );
      outer.animateTo(1);
      await tester.pumpAndSettle();
      // 在内层 spot 上横滑到 futures：按下同时落在外层 trade_tab 与内层 spot 里。
      await tester.fling(find.text('t0'), const Offset(-600, 0), 2000);
      await tester.pumpAndSettle();
      expect(inner.index, 1);
      expect(outer.index, 1, reason: '内层滑到头之前外层不动');
      events.clear();

      unawaited(nav.currentState!.pushNamed('/detail'));
      await tester.pumpAndSettle();
      expect(routeEvents().single.from?.path, '/trade_tab');
    });

    testWidgets('没起名的子页不进 path：轮播 banner 之类不会冒出来', (tester) async {
      final outer = tabController(2);
      final banner = tabController(3);
      final nav = await pumpApp(
        tester,
        home: tabs(
          outer,
          const <String?>['home_tab', 'trade_tab'],
          children: <Widget>[
            const Text('home'),
            // 页面里的轮播：同样包了 Scope，但没起名。
            tabs(banner, const <String?>[null, null, null]),
          ],
        ),
      );
      outer.animateTo(1);
      await tester.pumpAndSettle();
      banner.animateTo(2);
      await tester.pumpAndSettle();
      // 点在轮播里：轮播没起名，取它外面那层有名字的 tab。
      await tapText(tester, 't2');
      events.clear();

      unawaited(nav.currentState!.pushNamed('/detail'));
      await tester.pumpAndSettle();

      expect(routeEvents().single.from?.path, '/trade_tab');
    });

    testWidgets('整层都没起名：path 只有路由名', (tester) async {
      final controller = tabController(3);
      final nav = await pumpApp(
        tester,
        home: tabs(controller, const <String?>[null, null, null]),
      );
      controller.animateTo(2);
      await tester.pumpAndSettle();
      events.clear();

      unawaited(nav.currentState!.pushNamed('/detail'));
      await tester.pumpAndSettle();

      expect(routeEvents().single.from?.path, '/');
    });

    testWidgets('tab 内独立路由栈：path 以外层 tab 的 path 开头', (tester) async {
      final controller = tabController(2);
      final inner = GlobalKey<NavigatorState>();
      await pumpApp(
        tester,
        home: tabs(
          controller,
          const <String?>['feed', 'mine'],
          children: <Widget>[
            Navigator(
              key: inner,
              observers: <NavigatorObserver>[FlRouteObserverProxy()],
              onGenerateRoute: (settings) => MaterialPageRoute<void>(
                settings: settings,
                builder: (_) => Text('inner ${settings.name}'),
              ),
            ),
            const Text('mine'),
          ],
        ),
      );
      events.clear();

      unawaited(inner.currentState!.pushNamed('/feed/detail'));
      await tester.pumpAndSettle();

      final event = routeEvents().single;
      expect(event.to?.name, '/feed/detail');
      expect(event.to?.path, '/feed/feed/detail');

      // 栈里没起名的路由（栈内弹窗、没设 settings 的页面）：path 为 null，
      // 不借用外层 tab 的 path——否则会和栈的根页面同一个 path。
      events.clear();
      unawaited(
        showDialog<void>(
          context: inner.currentContext!,
          useRootNavigator: false,
          builder: (_) => const Text('dialog'),
        ),
      );
      await tester.pumpAndSettle();
      final dialog = routeEvents().single;
      expect(dialog.from?.path, '/feed/feed/detail');
      expect(dialog.to?.name, isNull);
      expect(dialog.to?.path, isNull);

      events.clear();
      inner.currentState!.pop();
      await tester.pumpAndSettle();
      expect(routeEvents().single.from?.path, isNull);
      expect(routeEvents().single.to?.path, '/feed/feed/detail');

      // 栈的根路由叫 `/`：就是外层那一页本身，path 是外层 tab 的 path。
      events.clear();
      inner.currentState!.pop();
      await tester.pumpAndSettle();
      expect(routeEvents().single.to?.name, '/');
      expect(routeEvents().single.to?.path, '/feed');
    });

    testWidgets('tab 内独立路由栈：点栈里的页面、往外层 Navigator 上跳，from 是外层那个 tab', (
      tester,
    ) async {
      // 一次按下同时落在两层路由里：外层路由的 tab 子页、内层路由栈里的页面。
      // 导航发在哪一层的 Navigator 上，就用那一层路由里被按到的子页。
      final controller = tabController(2);
      final inner = GlobalKey<NavigatorState>();
      final innerTabs = tabController(2);
      final nav = await pumpApp(
        tester,
        home: tabs(
          controller,
          const <String?>['feed', 'mine'],
          children: <Widget>[
            Navigator(
              key: inner,
              observers: <NavigatorObserver>[FlRouteObserverProxy()],
              onGenerateRoute: (settings) => MaterialPageRoute<void>(
                settings: const RouteSettings(name: '/list'),
                builder: (_) => tabs(innerTabs, const <String?>['hot', 'new']),
              ),
            ),
            const Text('mine'),
          ],
        ),
      );
      await tapText(tester, 't0');
      events.clear();

      // 发在外层：from 是外层路由里被按到的那个 tab。
      unawaited(nav.currentState!.pushNamed('/detail'));
      await tester.pumpAndSettle();
      expect(routeEvents().single.from?.path, '/feed');

      events.clear();
      nav.currentState!.pop();
      await tester.pumpAndSettle();
      expect(routeEvents().single.to?.path, '/feed');

      // 发在内层：from 是内层路由里被按到的那个子页。
      await tapText(tester, 't0');
      events.clear();
      unawaited(
        inner.currentState!.push(
          MaterialPageRoute<void>(
            settings: const RouteSettings(name: '/item'),
            builder: (_) => const Text('item'),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(routeEvents().single.from?.path, '/feed/list/hot');
      expect(routeEvents().single.to?.path, '/feed/item');
    });

    testWidgets('停留事件里的路由只到路由名，不补子页', (tester) async {
      FlPageTracker.instance.debugResetStays();
      addTearDown(FlPageTracker.instance.debugResetStays);
      final stays = <FlPageRouteStayEvent>[];
      final sub = FlPageTracker.instance.on<FlPageRouteStayEvent>().listen(
        stays.add,
      );
      addTearDown(() => unawaited(sub.cancel()));

      final controller = tabController(3);
      final nav = await pumpApp(
        tester,
        home: tabs(controller, const <String?>[
          'home_tab',
          'mine',
          'trade_tab',
        ]),
      );
      controller.animateTo(2);
      await tester.pumpAndSettle();

      unawaited(nav.currentState!.pushNamed('/detail'));
      await tester.pumpAndSettle();

      final stay = stays.singleWhere((e) => e.route.name == '/');
      expect(stay.route.path, '/', reason: '这段停留跨过了好几个 tab');
    });

    test('手动构造的 FlRouteInfo：不给 path 时等于 name', () {
      expect(
        const FlRouteInfo(kind: FlPageKind.dialog, name: 'confirm').path,
        'confirm',
      );
      expect(const FlRouteInfo(kind: FlPageKind.overlay).path, isNull);
      expect(
        const FlRouteInfo(
          kind: FlPageKind.page,
          name: '/home',
          path: '/home/trade',
        ).toMap()['path'],
        '/home/trade',
      );
    });

    group('子页给了 path', () {
      // home 页是路由 /home，三个 tab 的 path 是 /feed、/follow、/trade，
      // 另给了别名。
      const paths = <String?>['/feed', '/follow', '/trade'];
      const aliases = <String?>['推荐', '关注', '交易'];

      Future<(GlobalKey<NavigatorState>, TabController)> pumpHome(
        WidgetTester tester, {
        List<String?> paths = paths,
        Duration? animationDuration,
      }) async {
        final controller = TabController(
          length: 3,
          vsync: const TestVSync(),
          animationDuration: animationDuration,
        );
        addTearDown(controller.dispose);
        final nav = await pumpApp(tester);
        unawaited(
          nav.currentState!.push(
            MaterialPageRoute<void>(
              settings: const RouteSettings(name: '/home'),
              builder: (_) => TabBarView(
                controller: controller,
                children: FlPageIndexScope.wrapChildren(
                  controller: controller,
                  paths: paths,
                  names: aliases,
                  children: const <Widget>[Text('t0'), Text('t1'), Text('t2')],
                ),
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        events.clear();
        return (nav, controller);
      }

      testWidgets('切换子页：from / to 的 path 是路由 path 拼子 path，name 是别名', (
        tester,
      ) async {
        final (_, controller) = await pumpHome(tester);

        controller.animateTo(2);
        await tester.pumpAndSettle();

        final event = indexEvents().single;
        expect(event.from.path, '/home/feed');
        expect(event.to.path, '/home/trade');
        expect(event.path, '/home/trade', reason: '事件上的 path 就是 to.path');
        expect(event.fromName, '推荐');
        expect(event.toName, '交易');
        expect(event.to.isDefaultName, isFalse);
        expect(
          (event.toMap()['to']! as Map<String, Object?>)['path'],
          '/home/trade',
        );
      });

      testWidgets('从子页 push：from.path 带子 path；返回时 to.path 同样', (tester) async {
        final (nav, controller) = await pumpHome(tester);
        controller.animateTo(2);
        await tester.pumpAndSettle();
        await tapText(tester, 't2');
        events.clear();

        unawaited(nav.currentState!.pushNamed('/detail'));
        await tester.pumpAndSettle();

        final push = routeEvents().single;
        expect(push.from?.name, '/home', reason: 'name 仍是路由名');
        expect(push.from?.path, '/home/trade');
        expect(push.to?.path, '/detail');

        events.clear();
        nav.currentState!.pop();
        await tester.pumpAndSettle();

        final pop = routeEvents().single;
        expect(pop.from?.path, '/detail');
        expect(pop.to?.name, '/home');
        expect(pop.to?.path, '/home/trade');
      });

      testWidgets('从子页弹 dialog / bottom sheet：from.path 同样带子 path', (
        tester,
      ) async {
        final (nav, controller) = await pumpHome(tester);
        controller.animateTo(1);
        await tester.pumpAndSettle();
        await tapText(tester, 't1');
        events.clear();
        final context = nav.currentContext!;

        unawaited(
          showDialog<void>(
            context: context,
            routeSettings: const RouteSettings(name: 'confirm'),
            builder: (_) => const Text('dialog'),
          ),
        );
        await tester.pumpAndSettle();
        expect(routeEvents().single.from?.path, '/home/follow');
        expect(routeEvents().single.to?.path, 'confirm');

        events.clear();
        nav.currentState!.pop();
        await tester.pumpAndSettle();
        expect(routeEvents().single.to?.path, '/home/follow');

        events.clear();
        unawaited(
          showModalBottomSheet<void>(
            context: context,
            routeSettings: const RouteSettings(name: 'share'),
            builder: (_) => const Text('sheet'),
          ),
        );
        await tester.pumpAndSettle();
        expect(routeEvents().single.from?.path, '/home/follow');
      });

      testWidgets('不带动画跳到没构建过的子页：to 的 path 与别名从整层的表里查', (tester) async {
        final (_, controller) = await pumpHome(
          tester,
          animationDuration: Duration.zero,
        );
        expect(find.text('t2'), findsNothing, reason: '第 2 页还没构建');

        controller.index = 2;
        await tester.pumpAndSettle();

        final event = indexEvents().single;
        expect(event.to.path, '/home/trade');
        expect(event.toName, '交易');
      });

      testWidgets('path 开头没写 / 也拼得对；某一页没给 path 时用它的名字', (tester) async {
        final (_, controller) = await pumpHome(
          tester,
          paths: const <String?>['feed', null, '/trade'],
        );

        controller.animateTo(1);
        await tester.pumpAndSettle();

        final event = indexEvents().single;
        expect(event.from.path, '/home/feed');
        expect(event.to.path, '/home/关注', reason: '没给 path：用名字当这一段');
      });

      testWidgets('没名字的路由里有子页：路由事件的 path 为 null，不是裸的子 path', (tester) async {
        final controller = tabController(3);
        final nav = await pumpApp(tester);
        // 不设 settings 的 push：路由没有名字。
        unawaited(
          nav.currentState!.push(
            MaterialPageRoute<void>(
              builder: (_) => tabs(controller, const <String?>['a', 'b', 'c']),
            ),
          ),
        );
        await tester.pumpAndSettle();
        events.clear();

        unawaited(nav.currentState!.pushNamed('/detail'));
        await tester.pumpAndSettle();
        final push = routeEvents().single;
        expect(push.from?.name, isNull);
        expect(push.from?.path, isNull, reason: '否则是 /a，和真正的 /a 路由撞名');

        events.clear();
        nav.currentState!.pop();
        await tester.pumpAndSettle();
        expect(routeEvents().single.to?.path, isNull);
      });

      testWidgets('路由名带 query：path 里的路由段去掉 query，子 path 照常拼在后面', (
        tester,
      ) async {
        final controller = tabController(2);
        final nav = await pumpApp(tester);
        unawaited(
          nav.currentState!.push(
            MaterialPageRoute<void>(
              settings: const RouteSettings(name: '/reset?token=abc#top'),
              builder: (_) => tabs(controller, const <String?>['a', 'b']),
            ),
          ),
        );
        await tester.pumpAndSettle();
        events.clear();

        controller.animateTo(1);
        await tester.pumpAndSettle();
        expect(indexEvents().single.to.path, '/reset/b');
        await tapText(tester, 't1');

        events.clear();
        unawaited(nav.currentState!.pushNamed('/detail'));
        await tester.pumpAndSettle();
        final push = routeEvents().single;
        expect(push.from?.name, '/reset?token=abc#top', reason: 'name 仍是原样');
        expect(push.from?.path, '/reset/b');
        expect(jsonEncode(push.toMap()['from']), contains('token'));
        expect(
          (push.toMap()['from']! as Map<String, Object?>)['path'],
          isNot(contains('token')),
        );
      });

      testWidgets('点页面自己的按钮（子页外面）：from 只是路由自己的 path，返回时 to 同样', (tester) async {
        final controller = tabController(3);
        final nav = await pumpApp(tester);
        unawaited(
          nav.currentState!.push(
            MaterialPageRoute<void>(
              settings: const RouteSettings(name: '/home'),
              builder: (_) => Column(
                children: <Widget>[
                  const Text('parent'),
                  Expanded(
                    child: tabs(controller, const <String?>['a', 'b', 'c']),
                  ),
                ],
              ),
            ),
          ),
        );
        await tester.pumpAndSettle();
        controller.animateTo(1);
        await tester.pumpAndSettle();

        // 先点了子页，再点页面自己的按钮：以最后一次按下为准。
        await tapText(tester, 't1');
        await tapText(tester, 'parent');
        events.clear();
        unawaited(nav.currentState!.pushNamed('/detail'));
        await tester.pumpAndSettle();
        expect(routeEvents().single.from?.path, '/home');

        events.clear();
        nav.currentState!.pop();
        await tester.pumpAndSettle();
        expect(routeEvents().single.to?.path, '/home', reason: '与离开时一致');

        // 这回从子页里发起：from 带上子页，返回时同样。
        await tapText(tester, 't1');
        events.clear();
        unawaited(nav.currentState!.pushNamed('/detail'));
        await tester.pumpAndSettle();
        expect(routeEvents().single.from?.path, '/home/b');

        events.clear();
        nav.currentState!.pop();
        await tester.pumpAndSettle();
        expect(routeEvents().single.to?.path, '/home/b');
      });

      testWidgets('没有点击的导航（定时器、深链）：不补子页', (tester) async {
        final controller = tabController(2);
        final nav = await pumpApp(
          tester,
          home: tabs(controller, const <String?>['a', 'b']),
        );
        controller.animateTo(1);
        await tester.pumpAndSettle();
        events.clear();

        unawaited(nav.currentState!.pushNamed('/detail'));
        await tester.pumpAndSettle();
        expect(routeEvents().single.from?.path, '/');
      });

      testWidgets('横滑切 tab 后不再点击就导航：滑走的那一页不算，只用路由自己的 path', (tester) async {
        // 横滑的那一下按在旧页里。之后没有新的点击（进 tab 自动弹的窗、定时器、
        // 深链），旧页已经不在显示，不能再补到路由上。
        final (nav, controller) = await pumpHome(tester);
        await tester.fling(find.text('t0'), const Offset(-600, 0), 2000);
        await tester.pumpAndSettle();
        expect(controller.index, 1);
        events.clear();

        unawaited(nav.currentState!.pushNamed('/detail'));
        await tester.pumpAndSettle();
        expect(routeEvents().single.from?.path, '/home');

        events.clear();
        nav.currentState!.pop();
        await tester.pumpAndSettle();
        expect(routeEvents().single.to?.path, '/home', reason: '与离开时一致');

        // 滑过去之后再点一下新页：照常补上。
        await tapText(tester, 't1');
        events.clear();
        unawaited(nav.currentState!.pushNamed('/detail'));
        await tester.pumpAndSettle();
        expect(routeEvents().single.from?.path, '/home/follow');
      });

      testWidgets('切换事件关着时离开的路由：重新打开后返回，to 是关着时离开的那个子页', (tester) async {
        final (nav, controller) = await pumpHome(tester);
        // 开着：从 feed 发起，返回。
        await tapText(tester, 't0');
        unawaited(nav.currentState!.pushNamed('/a'));
        await tester.pumpAndSettle();
        nav.currentState!.pop();
        await tester.pumpAndSettle();

        // 关着：切到 follow，从 follow 发起。
        FlPageTracker.instance.changeEventsEnabled = false;
        addTearDown(() => FlPageTracker.instance.changeEventsEnabled = true);
        controller.index = 1;
        await tester.pumpAndSettle();
        await tapText(tester, 't1');
        unawaited(nav.currentState!.pushNamed('/b'));
        await tester.pumpAndSettle();

        // 重新打开后返回。
        FlPageTracker.instance.changeEventsEnabled = true;
        events.clear();
        nav.currentState!.pop();
        await tester.pumpAndSettle();
        expect(routeEvents().single.to?.path, '/home/follow');
      });
    });
  });

  group('子页切换事件', () {
    testWidgets('TabBarView：显式名字，每次切换只发一条', (tester) async {
      final controller = TabController(length: 3, vsync: const TestVSync());
      addTearDown(controller.dispose);
      await pumpApp(
        tester,
        home: TabBarView(
          controller: controller,
          children: FlPageIndexScope.wrapChildren(
            controller: controller,
            names: const <String?>['feed', 'follow', null],
            children: const <Widget>[Text('t0'), Text('t1'), Text('t2')],
          ),
        ),
      );
      expect(indexEvents(), isEmpty, reason: '首次确定页码不是切换');

      controller.animateTo(1);
      await tester.pumpAndSettle();

      var event = indexEvents().single;
      expect(event.fromName, 'feed');
      expect(event.toName, 'follow');
      expect(event.fromIndex, 0);
      expect(event.toIndex, 1);
      expect(event.depth, 0);
      expect(event.path, '/follow', reason: '没给 path：路由 path 拼名字');
      expect(event.route?.name, '/');
      expect(event.isOnScreen, isTrue);
      expect(event.to.isDefaultName, isFalse);
      expect(event.from.kind, FlPageKind.indexedPage);

      events.clear();
      controller.animateTo(2);
      await tester.pumpAndSettle();

      event = indexEvents().single;
      expect(event.toName, 'TabBarView_2', reason: '没起名的页用默认名字，不带路由名');
      expect(event.to.isDefaultName, isTrue);
    });

    testWidgets('PageView：默认名字是 PageView_页码，掠过的中间页不发事件', (tester) async {
      final controller = PageController();
      addTearDown(controller.dispose);
      await pumpApp(
        tester,
        home: PageView.builder(
          controller: controller,
          itemCount: 5,
          itemBuilder: FlPageIndexScope.wrapItemBuilder(
            controller: controller,
            builder: (_, index) => Text('p$index'),
          ),
        ),
      );

      unawaited(
        controller.animateToPage(
          3,
          duration: const Duration(milliseconds: 300),
          curve: Curves.linear,
        ),
      );
      await tester.pumpAndSettle();

      final event = indexEvents().single;
      expect(event.fromName, 'PageView_0');
      expect(event.toName, 'PageView_3');
      expect(event.path, '/PageView_3');
    });

    testWidgets('PageView：旧页途中被回收，from 仍是它显式起的名字', (tester) async {
      final controller = PageController();
      addTearDown(controller.dispose);
      await pumpApp(
        tester,
        home: PageView.builder(
          controller: controller,
          itemCount: 6,
          itemBuilder: FlPageIndexScope.wrapItemBuilder(
            controller: controller,
            nameBuilder: (index) => 'video_$index',
            builder: (_, index) => Text('p$index'),
          ),
        ),
      );

      unawaited(
        controller.animateToPage(
          5,
          duration: const Duration(milliseconds: 300),
          curve: Curves.linear,
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('p0'), findsNothing, reason: '第 0 页已被回收');

      final event = indexEvents().single;
      expect(event.fromName, 'video_0');
      expect(event.toName, 'video_5');
      expect(event.from.isDefaultName, isFalse);
    });

    group('目标页还没构建就提交了页码，名字从整层的名字表里查', () {
      // TabController.index = n、animationDuration 为零、jumpToPage 都会在
      // 目标页构建之前提交页码。之前只能查到已挂载的页登记的名字，to 会退回
      // `容器类型_页码`。

      Future<TabController> pumpTabs(WidgetTester tester) async {
        // 切 tab 不做动画：TabBarView 直接 jumpToPage，页码在目标页构建前就提交。
        final controller = TabController(
          length: 5,
          vsync: const TestVSync(),
          animationDuration: Duration.zero,
        );
        addTearDown(controller.dispose);
        await pumpApp(
          tester,
          home: TabBarView(
            controller: controller,
            children: FlPageIndexScope.wrapChildren(
              controller: controller,
              names: const <String?>['a', 'b', 'c', 'd', null],
              children: const <Widget>[
                Text('t0'),
                Text('t1'),
                Text('t2'),
                Text('t3'),
                Text('t4'),
              ],
            ),
          ),
        );
        return controller;
      }

      testWidgets('TabBarView：不带动画切到没构建过的页', (tester) async {
        final controller = await pumpTabs(tester);
        expect(find.text('t3'), findsNothing, reason: '第 3 页还没构建');

        controller.index = 3;
        await tester.pumpAndSettle();

        final event = indexEvents().single;
        expect(event.fromName, 'a');
        expect(event.toName, 'd');
        expect(event.to.isDefaultName, isFalse);
        expect(event.path, '/d');

        // 跳回来：from 是刚才那页，此时它已被回收。
        events.clear();
        controller.index = 0;
        await tester.pumpAndSettle();
        expect(indexEvents().single.fromName, 'd');
        expect(indexEvents().single.toName, 'a');
      });

      testWidgets('TabBarView：名字表里没起名的页仍用默认名字', (tester) async {
        final controller = await pumpTabs(tester);

        controller.index = 4;
        await tester.pumpAndSettle();

        final event = indexEvents().single;
        expect(event.toName, 'TabBarView_4');
        expect(event.to.isDefaultName, isTrue);
      });

      testWidgets('PageView.builder：jumpToPage 用 nameBuilder 给没构建过的页起名', (
        tester,
      ) async {
        final controller = PageController();
        addTearDown(controller.dispose);
        await pumpApp(
          tester,
          home: PageView.builder(
            controller: controller,
            itemCount: 10,
            itemBuilder: FlPageIndexScope.wrapItemBuilder(
              controller: controller,
              nameBuilder: (index) => 'video_$index',
              builder: (_, index) => Text('p$index'),
            ),
          ),
        );

        controller.jumpToPage(7);
        await tester.pumpAndSettle();

        final event = indexEvents().single;
        expect(event.fromName, 'video_0');
        expect(event.toName, 'video_7');
        expect(event.to.isDefaultName, isFalse);
      });

      testWidgets('nameBuilder 抛异常：退回默认名字，事件照发', (tester) async {
        final controller = PageController();
        addTearDown(controller.dispose);
        // 只让第一次 nameBuilder(7) 抛：那一次是 jumpToPage 当场提交页码、
        // 第 7 页还没构建时查名字表；之后构建第 7 页再调就正常返回。
        var threw = false;
        await pumpApp(
          tester,
          home: PageView.builder(
            controller: controller,
            itemCount: 10,
            itemBuilder: FlPageIndexScope.wrapItemBuilder(
              controller: controller,
              nameBuilder: (index) {
                if (index == 7 && !threw) {
                  threw = true;
                  throw StateError('x');
                }
                return 'video_$index';
              },
              builder: (_, index) => Text('p$index'),
            ),
          ),
        );

        final errors = await _reportedErrors(() async {
          controller.jumpToPage(7);
          await tester.pumpAndSettle();
        });

        expect(errors, <Matcher>[isStateError]);
        final event = indexEvents().single;
        expect(event.fromName, 'video_0');
        expect(event.toName, 'PageView_7');
        expect(event.to.isDefaultName, isTrue);
        expect(find.text('p7'), findsOneWidget, reason: '导航本身不受影响');
      });

      testWidgets('自己构造的 Scope 没有名字表，行为不变', (tester) async {
        final controller = TabController(
          length: 3,
          vsync: const TestVSync(),
          animationDuration: Duration.zero,
        );
        addTearDown(controller.dispose);
        await pumpApp(
          tester,
          home: TabBarView(
            controller: controller,
            children: <Widget>[
              for (var i = 0; i < 3; i++)
                FlPageIndexScope(
                  pageIndex: i,
                  controller: controller,
                  pageName: 'tab$i',
                  child: Text('t$i'),
                ),
            ],
          ),
        );

        controller.index = 2;
        await tester.pumpAndSettle();

        final event = indexEvents().single;
        expect(event.fromName, 'tab0');
        expect(event.toName, 'TabBarView_2', reason: '没构建的页查不到它的名字');
      });
    });

    testWidgets('IndexedStack：默认 IndexedStack_页码，containerName 可改前缀', (
      tester,
    ) async {
      final index = ValueNotifier<int>(0);
      final custom = ValueNotifier<int>(0);
      addTearDown(index.dispose);
      addTearDown(custom.dispose);
      await pumpApp(
        tester,
        home: Column(
          children: <Widget>[
            Expanded(
              child: IndexedStack(
                children: FlPageIndexScope.wrapChildren(
                  controller: index,
                  children: const <Widget>[Text('a0'), Text('a1')],
                ),
              ),
            ),
            Expanded(
              child: IndexedStack(
                children: FlPageIndexScope.wrapChildren(
                  controller: custom,
                  containerName: 'HomeTabs',
                  children: const <Widget>[Text('b0'), Text('b1')],
                ),
              ),
            ),
          ],
        ),
      );

      index.value = 1;
      await tester.pump();
      expect(indexEvents().single.fromName, 'IndexedStack_0');
      expect(indexEvents().single.toName, 'IndexedStack_1');

      events.clear();
      custom.value = 1;
      await tester.pump();
      expect(indexEvents().single.fromName, 'HomeTabs_0');
      expect(indexEvents().single.toName, 'HomeTabs_1');
    });

    testWidgets('嵌套：path 是从路由名开始到新页的名字链', (tester) async {
      final outer = ValueNotifier<int>(0);
      final inner = TabController(length: 2, vsync: const TestVSync());
      addTearDown(outer.dispose);
      addTearDown(inner.dispose);
      await pumpApp(
        tester,
        home: IndexedStack(
          children: FlPageIndexScope.wrapChildren(
            controller: outer,
            names: const <String?>['home', 'mine'],
            children: <Widget>[
              TabBarView(
                controller: inner,
                children: FlPageIndexScope.wrapChildren(
                  controller: inner,
                  names: const <String?>['feed', 'hot'],
                  children: const <Widget>[_NameProbe(), Text('hot')],
                ),
              ),
              const Text('mine'),
            ],
          ),
        ),
      );

      // 子页读得到自己的名字与名字链。
      final probe = tester.state<_NameProbeState>(find.byType(_NameProbe));
      expect(probe.pageName, 'feed');
      expect(probe.pagePath, '/home/feed');

      inner.animateTo(1);
      await tester.pumpAndSettle();
      var event = indexEvents().single;
      expect(event.path, '/home/hot');
      expect(event.depth, 1);
      expect(event.isParentVisible, isTrue);

      events.clear();
      outer.value = 1;
      await tester.pump();
      event = indexEvents().single;
      expect(event.path, '/mine');
      expect(event.depth, 0);

      // 外层已经切走，内层再换页：照发，但标记为不在屏幕上。
      events.clear();
      inner.index = 0;
      await tester.pumpAndSettle();
      event = indexEvents().single;
      expect(event.toName, 'feed');
      expect(event.isParentVisible, isFalse);
      expect(event.isOnScreen, isFalse);
    });

    testWidgets('被 dialog 盖住时换页：isRouteCurrent 为 false', (tester) async {
      final index = ValueNotifier<int>(0);
      addTearDown(index.dispose);
      final nav = await pumpApp(
        tester,
        home: IndexedStack(
          children: FlPageIndexScope.wrapChildren(
            controller: index,
            children: const <Widget>[Text('a0'), Text('a1')],
          ),
        ),
      );
      unawaited(
        showDialog<void>(
          context: nav.currentContext!,
          builder: (_) => const AlertDialog(),
        ),
      );
      await tester.pumpAndSettle();
      events.clear();

      index.value = 1;
      await tester.pump();

      expect(indexEvents().single.isRouteCurrent, isFalse);
      expect(indexEvents().single.isOnScreen, isFalse);
    });

    testWidgets('两个容器共用一个控制器：一个销毁不会删掉另一个登记的名字', (tester) async {
      final index = ValueNotifier<int>(0);
      final showSecond = ValueNotifier<bool>(true);
      addTearDown(index.dispose);
      addTearDown(showSecond.dispose);
      await pumpApp(
        tester,
        home: ValueListenableBuilder<bool>(
          valueListenable: showSecond,
          builder: (_, show, _) => Column(
            children: <Widget>[
              // 后挂载的那个接手了名字表；它销毁时不该连带删掉。
              Expanded(
                child: IndexedStack(
                  children: FlPageIndexScope.wrapChildren(
                    controller: index,
                    names: const <String?>['a', 'b'],
                    children: const <Widget>[Text('x0'), Text('x1')],
                  ),
                ),
              ),
              if (show)
                Expanded(
                  child: IndexedStack(
                    children: FlPageIndexScope.wrapChildren(
                      controller: index,
                      children: const <Widget>[Text('y0'), Text('y1')],
                    ),
                  ),
                ),
            ],
          ),
        ),
      );

      showSecond.value = false;
      await tester.pump();
      index.value = 1;
      await tester.pump();

      expect(indexEvents().single.fromName, 'a');
      expect(indexEvents().single.toName, 'b');
    });

    testWidgets('两个容器共用一个控制器且都起了名：一条事件的两端出自同一个容器', (tester) async {
      final controller = TabController(
        length: 5,
        vsync: const TestVSync(),
        animationDuration: Duration.zero,
      );
      addTearDown(controller.dispose);
      Widget tabs(String prefix) => TabBarView(
        controller: controller,
        children: FlPageIndexScope.wrapChildren(
          controller: controller,
          names: <String?>[for (var i = 0; i < 5; i++) '$prefix$i'],
          children: <Widget>[for (var i = 0; i < 5; i++) Text('$prefix-$i')],
        ),
      );
      await pumpApp(
        tester,
        home: Column(
          children: <Widget>[
            Expanded(child: tabs('a')),
            Expanded(child: tabs('b')),
          ],
        ),
      );

      // 第 4 页在两个容器里都还没构建。
      controller.index = 4;
      await tester.pumpAndSettle();

      final event = indexEvents().single;
      expect(
        (event.fromName, event.toName),
        anyOf(('a0', 'a4'), ('b0', 'b4')),
        reason: '不能一端取 a 的名字、另一端取 b 的',
      );
    });

    testWidgets('routeNameResolver 每个路由只问一次，不随依赖变化重复调用', (tester) async {
      final index = ValueNotifier<int>(0);
      addTearDown(index.dispose);
      var calls = 0;
      FlPageTracker.instance.routeNameResolver = (_) {
        calls++;
        return 'resolved';
      };
      final nav = GlobalKey<NavigatorState>();
      await tester.pumpWidget(
        MaterialApp(
          navigatorKey: nav,
          navigatorObservers: <NavigatorObserver>[FlRouteObserver()],
          // 不把 settings 传给路由，于是它没有名字，Scope 只能去问 resolver。
          onGenerateRoute: (_) => MaterialPageRoute<void>(
            builder: (_) => IndexedStack(
              children: FlPageIndexScope.wrapChildren(
                controller: index,
                children: const <Widget>[Text('a0')],
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final afterMount = calls;

      // 盖上一个 dialog 再关掉：路由的 isCurrent 来回变，Scope 的依赖随之变化。
      unawaited(
        showDialog<void>(
          context: nav.currentContext!,
          routeSettings: const RouteSettings(name: 'named'),
          builder: (_) => const AlertDialog(),
        ),
      );
      await tester.pumpAndSettle();
      nav.currentState!.pop();
      await tester.pumpAndSettle();

      expect(afterMount, greaterThan(0));
      // 路由事件各问一次是另一回事，这里只关心 Scope 不再重复问。
      final scope = tester.widget<FlPageIndexScope>(
        find.byType(FlPageIndexScope),
      );
      expect(scope.pageName, isNull);
      expect(
        calls - afterMount,
        lessThanOrEqualTo(2),
        reason: 'dialog 的 push / pop 两条路由事件各描述一次下层路由，Scope 自己不再问',
      );
    });

    testWidgets('names 长度对不上会断言', (tester) async {
      final index = ValueNotifier<int>(0);
      addTearDown(index.dispose);
      expect(
        () => FlPageIndexScope.wrapChildren(
          controller: index,
          names: const <String?>['only-one'],
          children: const <Widget>[Text('a'), Text('b')],
        ),
        throwsAssertionError,
      );
    });
  });

  group('出口本身', () {
    testWidgets('没有订阅者时不攒事件', (tester) async {
      unawaited(subscription.cancel());
      expect(FlPageTracker.instance.hasListener, isFalse);

      final nav = await pumpApp(tester);
      unawaited(nav.currentState!.pushNamed('/detail'));
      await tester.pumpAndSettle();

      final lateEvents = <FlPageEvent>[];
      final lateSubscription = FlPageTracker.instance.events.listen(
        lateEvents.add,
      );
      await tester.pump();
      expect(lateEvents, isEmpty);
      unawaited(lateSubscription.cancel());
    });

    testWidgets('emit 可以把外部弹层并进同一条流', (tester) async {
      FlPageTracker.instance.emit(
        FlRouteChangeEvent(
          action: FlRouteAction.push,
          route: const FlRouteInfo(
            kind: FlPageKind.dialog,
            name: 'smart_dialog',
          ),
        ),
      );
      await tester.pump();

      expect(routeEvents().single.to?.name, 'smart_dialog');
      expect(routeEvents().single.from, isNull);
      // 构造时按主角的类别自动分到弹层那一类。
      expect(routeEvents().single, isA<FlPopupRouteChangeEvent>());
      expect(routeEvents().single.toMap()['popup'], isTrue);
    });

    test('FlRouteChangeEvent 按主角的类别分成普通页面与弹层两种', () {
      FlRouteChangeEvent of(FlPageKind kind) => FlRouteChangeEvent(
        action: FlRouteAction.push,
        route: FlRouteInfo(kind: kind, name: kind.name),
      );

      expect(of(FlPageKind.page), isA<FlPageRouteChangeEvent>());
      for (final kind in <FlPageKind>[
        FlPageKind.dialog,
        FlPageKind.bottomSheet,
        FlPageKind.popup,
        FlPageKind.overlay,
      ]) {
        expect(of(kind), isA<FlPopupRouteChangeEvent>(), reason: '$kind');
        expect(of(kind).isPopup, isTrue, reason: '$kind');
      }
    });

    testWidgets('on<T>() 的五种订阅：普通页面、弹层、全部路由、换页、全部', (tester) async {
      final controller = PageController();
      addTearDown(controller.dispose);
      final nav = await pumpApp(
        tester,
        home: Scaffold(
          body: PageView(
            controller: controller,
            children: FlPageIndexScope.wrapChildren(
              controller: controller,
              children: const [Text('a'), Text('b')],
            ),
          ),
        ),
      );

      String describe(FlPageEvent e) => switch (e) {
        FlRouteChangeEvent() => '${e.action.name} ${e.route.name}',
        FlPageIndexChangeEvent() => '${e.fromName} -> ${e.toName}',
      };
      final pages = <String>[];
      final popups = <String>[];
      final routes = <String>[];
      final indexes = <String>[];
      final all = <String>[];
      final tracker = FlPageTracker.instance;
      final subs = <StreamSubscription<FlPageEvent>>[
        tracker.on<FlPageRouteChangeEvent>().listen(
          (e) => pages.add(describe(e)),
        ),
        tracker.on<FlPopupRouteChangeEvent>().listen(
          (e) => popups.add(describe(e)),
        ),
        tracker.on<FlRouteChangeEvent>().listen((e) => routes.add(describe(e))),
        tracker.on<FlPageIndexChangeEvent>().listen(
          (e) => indexes.add(describe(e)),
        ),
        tracker.on<FlPageEvent>().listen((e) => all.add(describe(e))),
      ];

      controller.jumpToPage(1);
      await tester.pumpAndSettle();

      unawaited(nav.currentState!.pushNamed('/detail'));
      await tester.pumpAndSettle();
      final detail = tester.element(find.text('page /detail'));

      unawaited(
        showDialog<void>(
          context: detail,
          routeSettings: const RouteSettings(name: 'confirm'),
          builder: (_) => const Text('dialog'),
        ),
      );
      await tester.pumpAndSettle();
      nav.currentState!.pop();
      await tester.pumpAndSettle();

      unawaited(
        showModalBottomSheet<void>(
          context: detail,
          routeSettings: const RouteSettings(name: 'share'),
          builder: (_) => const Text('sheet'),
        ),
      );
      await tester.pumpAndSettle();
      nav.currentState!.pop();
      await tester.pumpAndSettle();

      nav.currentState!.pop();
      await tester.pumpAndSettle();

      for (final sub in subs) {
        unawaited(sub.cancel());
      }

      expect(pages, <String>['push /detail', 'pop /detail']);
      expect(popups, <String>[
        'push confirm',
        'pop confirm',
        'push share',
        'pop share',
      ]);
      expect(routes, <String>[
        'push /detail',
        'push confirm',
        'pop confirm',
        'push share',
        'pop share',
        'pop /detail',
      ]);
      expect(indexes, <String>['PageView_0 -> PageView_1']);
      expect(all, <String>[...indexes, ...routes]);
    });
  });
}

class _NameProbe extends StatefulWidget {
  const _NameProbe();

  @override
  State<_NameProbe> createState() => _NameProbeState();
}

class _NameProbeState extends State<_NameProbe>
    with FlPageLifecycleMixin<_NameProbe> {
  @override
  bool get observePageIndex => true;

  @override
  Widget build(BuildContext context) => const Text('feed');
}

/// 运行 [body]，收集期间经 `FlutterError.reportError` 上报的异常。
///
/// 一次操作里上报不止一个异常时，`tester.takeException()` 只会给出一句
/// 「Multiple exceptions」的汇总，拿不到各自的类型，所以自己接。
Future<List<Object>> _reportedErrors(Future<void> Function() body) async {
  final errors = <Object>[];
  final previous = FlutterError.onError;
  FlutterError.onError = (details) => errors.add(details.exception);
  try {
    await body();
  } finally {
    FlutterError.onError = previous;
  }
  return errors;
}
