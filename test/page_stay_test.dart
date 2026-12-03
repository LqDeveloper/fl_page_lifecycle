import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:fl_page_lifecycle/fl_page_lifecycle.dart';
import 'package:fl_page_lifecycle/src/tracker/fl_navigator_scope.dart';

/// 停留时长的契约：普通页面、弹层、容器子页各自「看得见」多久，在结束时
/// 从 `FlPageTracker.on<FlPageStayEvent>()` 发出，页面侧不需要混入任何东西。
void main() {
  late List<FlPageStayEvent> stays;
  late StreamSubscription<FlPageStayEvent> subscription;
  late DateTime now;

  void elapse(Duration duration) => now = now.add(duration);

  setUp(() {
    now = DateTime(2026, 1, 1, 12);
    FlPageTracker.instance.debugResetStays();
    FlPageTracker.instance.debugStayClock = () => now;
    stays = <FlPageStayEvent>[];
    subscription = FlPageTracker.instance.on<FlPageStayEvent>().listen(
      stays.add,
    );
  });

  tearDown(() {
    unawaited(subscription.cancel());
    FlPageTracker.instance.debugResetResolvers();
    FlPageTracker.instance.debugResetStays();
    FlPageTracker.instance.changeEventsEnabled = true;
  });

  Route<void> pageRoute(RouteSettings settings, Widget home) =>
      MaterialPageRoute<void>(
        settings: settings,
        builder: (_) => settings.name == '/'
            ? home
            : Scaffold(body: Text('page ${settings.name}')),
      );

  Future<GlobalKey<NavigatorState>> pumpApp(
    WidgetTester tester, {
    Widget home = const Scaffold(body: Text('home')),
    String? initialRoute,
  }) async {
    final nav = GlobalKey<NavigatorState>();
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: nav,
        initialRoute: initialRoute,
        navigatorObservers: <NavigatorObserver>[FlRouteObserver()],
        onGenerateRoute: (settings) => pageRoute(settings, home),
      ),
    );
    await tester.pumpAndSettle();
    stays.clear();
    return nav;
  }

  Future<void> toBackground(WidgetTester tester) async {
    for (final state in <AppLifecycleState>[
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    await tester.pump();
  }

  Future<void> toForeground(WidgetTester tester) async {
    for (final state in <AppLifecycleState>[
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]) {
      tester.binding.handleAppLifecycleStateChanged(state);
    }
    await tester.pump();
  }

  group('普通页面', () {
    testWidgets('被不透明页面盖住时结束（hidden），关闭时结束（closed）', (tester) async {
      final nav = await pumpApp(tester);

      elapse(const Duration(seconds: 3));
      unawaited(nav.currentState!.pushNamed('/detail'));
      await tester.pumpAndSettle();

      var stay = stays.single;
      expect(stay, isA<FlPageRouteStayEvent>());
      expect(stay.page.name, '/');
      expect(stay.page.kind, FlPageKind.page);
      expect(stay.duration, const Duration(seconds: 3));
      expect(stay.reason, FlPageStayEndReason.hidden);
      expect(stay.startTime, DateTime(2026, 1, 1, 12));
      expect(stay.endTime, DateTime(2026, 1, 1, 12, 0, 3));

      stays.clear();
      elapse(const Duration(seconds: 5));
      nav.currentState!.pop();
      await tester.pumpAndSettle();

      stay = stays.single;
      expect(stay.page.name, '/detail');
      expect(stay.duration, const Duration(seconds: 5));
      expect(stay.reason, FlPageStayEndReason.closed);

      // 首页重新露出来，是新的一次停留，从 pop 那一刻算起。
      stays.clear();
      elapse(const Duration(seconds: 2));
      unawaited(nav.currentState!.pushNamed('/other'));
      await tester.pumpAndSettle();

      stay = stays.single;
      expect(stay.page.name, '/');
      expect(stay.duration, const Duration(seconds: 2));
      expect(stay.startTime, DateTime(2026, 1, 1, 12, 0, 8));
    });

    testWidgets('pushReplacement：旧页 closed，新页从替换那一刻开始计时', (tester) async {
      final nav = await pumpApp(tester);
      unawaited(nav.currentState!.pushNamed('/a'));
      await tester.pumpAndSettle();
      stays.clear();

      elapse(const Duration(seconds: 4));
      unawaited(nav.currentState!.pushReplacementNamed('/b'));
      await tester.pumpAndSettle();

      final stay = stays.single;
      expect(stay.page.name, '/a');
      expect(stay.duration, const Duration(seconds: 4));
      expect(stay.reason, FlPageStayEndReason.closed);

      stays.clear();
      elapse(const Duration(seconds: 6));
      nav.currentState!.pop();
      await tester.pumpAndSettle();

      expect(stays.single.page.name, '/b');
      expect(stays.single.duration, const Duration(seconds: 6));
    });

    testWidgets('popUntil：路过的中间页不产生停留', (tester) async {
      final nav = await pumpApp(tester);
      unawaited(nav.currentState!.pushNamed('/a'));
      await tester.pumpAndSettle();
      unawaited(nav.currentState!.pushNamed('/b'));
      await tester.pumpAndSettle();
      unawaited(nav.currentState!.pushNamed('/c'));
      await tester.pumpAndSettle();
      stays.clear();

      elapse(const Duration(seconds: 7));
      nav.currentState!.popUntil((route) => route.isFirst);
      await tester.pumpAndSettle();

      // 只有真正看得见的 /c 结束了一次停留；/b、/a 露出的那一下与被 pop
      // 落在同一次同步调用里，用户一帧都没看到。
      expect(stays.single.page.name, '/c');
      expect(stays.single.duration, const Duration(seconds: 7));
      expect(stays.single.reason, FlPageStayEndReason.closed);

      stays.clear();
      elapse(const Duration(seconds: 1));
      unawaited(nav.currentState!.pushNamed('/d'));
      await tester.pumpAndSettle();
      expect(stays.single.page.name, '/');
      expect(stays.single.duration, const Duration(seconds: 1));
    });

    testWidgets('pushAndRemoveUntil：被清掉的旧页不再多报', (tester) async {
      final nav = await pumpApp(tester);
      unawaited(nav.currentState!.pushNamed('/a'));
      await tester.pumpAndSettle();
      stays.clear();

      elapse(const Duration(seconds: 2));
      unawaited(
        nav.currentState!.pushNamedAndRemoveUntil('/login', (_) => false),
      );
      await tester.pumpAndSettle();

      // /a 在新页盖上来时结束；'/' 早就被 /a 盖着，没有在计时。
      expect(stays.single.page.name, '/a');
      expect(stays.single.duration, const Duration(seconds: 2));
    });

    testWidgets('initialRoute 生成的多级栈：只有栈顶在计时', (tester) async {
      final nav = await pumpApp(tester, initialRoute: '/a/b');

      elapse(const Duration(seconds: 3));
      nav.currentState!.pop();
      await tester.pumpAndSettle();

      expect(stays.single.page.name, '/a/b');
      expect(stays.single.duration, const Duration(seconds: 3));

      stays.clear();
      elapse(const Duration(seconds: 4));
      nav.currentState!.pop();
      await tester.pumpAndSettle();

      // /a 是在 /a/b 被 pop 时才露出来的，之前被盖着的时间不算。
      expect(stays.single.page.name, '/a');
      expect(stays.single.duration, const Duration(seconds: 4));
    });
  });

  group('弹层', () {
    testWidgets('dialog 盖住时页面的停留不中断，dialog 自己有一次停留', (tester) async {
      final nav = await pumpApp(tester);

      elapse(const Duration(seconds: 2));
      unawaited(
        showDialog<void>(
          context: nav.currentContext!,
          routeSettings: const RouteSettings(name: 'confirm'),
          builder: (_) => const AlertDialog(content: Text('dialog')),
        ),
      );
      await tester.pumpAndSettle();
      expect(stays, isEmpty);

      elapse(const Duration(seconds: 5));
      nav.currentState!.pop();
      await tester.pumpAndSettle();

      final dialogStay = stays.single;
      expect(dialogStay, isA<FlPopupRouteStayEvent>());
      expect(dialogStay.page.name, 'confirm');
      expect(dialogStay.page.kind, FlPageKind.dialog);
      expect(dialogStay.duration, const Duration(seconds: 5));
      expect(dialogStay.reason, FlPageStayEndReason.closed);

      // 页面从头到尾都看得见：2 + 5 + 1 秒。
      stays.clear();
      elapse(const Duration(seconds: 1));
      unawaited(nav.currentState!.pushNamed('/detail'));
      await tester.pumpAndSettle();

      expect(stays.single.page.name, '/');
      expect(stays.single.duration, const Duration(seconds: 8));
    });

    testWidgets('bottom sheet 的停留', (tester) async {
      final nav = await pumpApp(tester);

      unawaited(
        showModalBottomSheet<void>(
          context: nav.currentContext!,
          routeSettings: const RouteSettings(name: 'share'),
          builder: (_) => const SizedBox(height: 100, child: Text('sheet')),
        ),
      );
      await tester.pumpAndSettle();
      elapse(const Duration(milliseconds: 1500));
      nav.currentState!.pop();
      await tester.pumpAndSettle();

      final stay = stays.single as FlPopupRouteStayEvent;
      expect(stay.route.name, 'share');
      expect(stay.route.kind, FlPageKind.bottomSheet);
      expect(stay.isPopup, isTrue);
      expect(stay.duration, const Duration(milliseconds: 1500));
    });

    testWidgets('弹层之上再 push 不透明页面：弹层和它下面的页面一起结束，返回后一起重新开始', (tester) async {
      final nav = await pumpApp(tester);
      unawaited(
        showDialog<void>(
          context: nav.currentContext!,
          routeSettings: const RouteSettings(name: 'confirm'),
          builder: (_) => const AlertDialog(content: Text('dialog')),
        ),
      );
      await tester.pumpAndSettle();

      elapse(const Duration(seconds: 3));
      unawaited(nav.currentState!.pushNamed('/detail'));
      await tester.pumpAndSettle();

      expect(stays.map((e) => e.page.name).toSet(), <String>{'/', 'confirm'});
      expect(
        stays.every((e) => e.reason == FlPageStayEndReason.hidden),
        isTrue,
      );
      expect(
        stays.every((e) => e.duration == const Duration(seconds: 3)),
        isTrue,
      );

      // /detail 返回：弹层和首页同时重新露出来。
      stays.clear();
      nav.currentState!.pop();
      await tester.pumpAndSettle();
      expect(stays.single.page.name, '/detail');

      stays.clear();
      elapse(const Duration(seconds: 2));
      nav.currentState!.pop(); // 关掉弹层
      await tester.pumpAndSettle();
      expect(stays.single.page.name, 'confirm');
      expect(stays.single.duration, const Duration(seconds: 2));
    });
  });

  group('App 前后台', () {
    testWidgets('退后台结束当前停留（background），回前台重新开始', (tester) async {
      final nav = await pumpApp(tester);
      addTearDown(
        () => tester.binding.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        ),
      );

      elapse(const Duration(seconds: 10));
      await toBackground(tester);

      expect(stays.single.page.name, '/');
      expect(stays.single.duration, const Duration(seconds: 10));
      expect(stays.single.reason, FlPageStayEndReason.background);

      // 后台里的一小时不计入。
      stays.clear();
      elapse(const Duration(hours: 1));
      await toForeground(tester);
      expect(stays, isEmpty);

      elapse(const Duration(seconds: 4));
      unawaited(nav.currentState!.pushNamed('/detail'));
      await tester.pumpAndSettle();

      expect(stays.single.page.name, '/');
      expect(stays.single.duration, const Duration(seconds: 4));
      expect(stays.single.reason, FlPageStayEndReason.hidden);
    });
  });

  group('App 前后台（各平台的状态序列）', () {
    setUp(() {
      addTearDown(
        () => TestWidgetsFlutterBinding.instance.handleAppLifecycleStateChanged(
          AppLifecycleState.resumed,
        ),
      );
    });

    testWidgets('Web / 桌面端只到 hidden、不会进 paused：同样算退后台', (tester) async {
      final nav = await pumpApp(tester);

      elapse(const Duration(seconds: 5));
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      await tester.pump();

      expect(stays.single.page.name, '/');
      expect(stays.single.duration, const Duration(seconds: 5));
      expect(stays.single.reason, FlPageStayEndReason.background);

      // 标签页切回来 / 窗口还原：hidden → inactive → resumed，没有经过 paused。
      stays.clear();
      elapse(const Duration(hours: 2));
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      elapse(const Duration(seconds: 3));
      unawaited(nav.currentState!.pushNamed('/detail'));
      await tester.pumpAndSettle();

      expect(stays.single.duration, const Duration(seconds: 3));
      expect(stays.single.reason, FlPageStayEndReason.hidden);
    });

    testWidgets('inactive 只是瞬时中断（来电、通知栏）：停留不中断', (tester) async {
      final nav = await pumpApp(tester);

      elapse(const Duration(seconds: 2));
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      await tester.pump();
      elapse(const Duration(seconds: 4));
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(stays, isEmpty);

      elapse(const Duration(seconds: 1));
      unawaited(nav.currentState!.pushNamed('/detail'));
      await tester.pumpAndSettle();
      expect(stays.single.duration, const Duration(seconds: 7));
    });

    testWidgets('页面建好时 App 已经不在前台：回到前台才开始计时', (tester) async {
      // 后台拉起、引擎预热：widget 树已经建好，用户还没看到。
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      final nav = await pumpApp(tester);

      elapse(const Duration(hours: 1));
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(stays, isEmpty, reason: '后台里那一小时没有在计时');

      elapse(const Duration(seconds: 6));
      unawaited(nav.currentState!.pushNamed('/detail'));
      await tester.pumpAndSettle();

      expect(stays.single.page.name, '/');
      expect(stays.single.duration, const Duration(seconds: 6));
      expect(stays.single.startTime, DateTime(2026, 1, 1, 13));
    });
  });

  group('时长的算法', () {
    testWidgets('时长 = 结束时刻 − 开始时刻，endTime 与之吻合', (tester) async {
      final nav = await pumpApp(tester);
      final start = now;

      elapse(const Duration(minutes: 2, milliseconds: 345));
      final end = now;
      unawaited(nav.currentState!.pushNamed('/detail'));
      await tester.pumpAndSettle();

      final stay = stays.single;
      expect(stay.startTime, start);
      expect(stay.endTime, end);
      expect(stay.duration, end.difference(start));
    });

    testWidgets('停留期间系统时间被往回调：时长按 0 报，不出负数', (tester) async {
      final nav = await pumpApp(tester);

      now = now.subtract(const Duration(minutes: 10));
      unawaited(nav.currentState!.pushNamed('/detail'));
      await tester.pumpAndSettle();

      expect(stays.single.duration, Duration.zero);
    });
  });

  group('容器子页', () {
    Widget tabs(TabController controller, {List<String?>? names}) => Scaffold(
      body: TabBarView(
        controller: controller,
        children: FlPageIndexScope.wrapChildren(
          controller: controller,
          names: names,
          children: const <Widget>[Text('tab0'), Text('tab1'), Text('tab2')],
        ),
      ),
    );

    testWidgets('TabBarView：换页时旧页结束（hidden），带名字、下标与路径', (tester) async {
      final controller = TabController(length: 3, vsync: const TestVSync());
      addTearDown(controller.dispose);
      await pumpApp(
        tester,
        home: tabs(controller, names: const <String?>['feed', 'follow', null]),
      );

      elapse(const Duration(seconds: 3));
      controller.animateTo(1);
      await tester.pumpAndSettle();

      var stay = stays.single as FlPageIndexStayEvent;
      expect(stay.name, 'feed');
      expect(stay.index, 0);
      expect(stay.page.kind, FlPageKind.indexedPage);
      expect(stay.path, '/feed');
      expect(stay.depth, 0);
      expect(stay.route?.name, '/');
      expect(stay.duration, const Duration(seconds: 3));
      expect(stay.reason, FlPageStayEndReason.hidden);

      stays.clear();
      elapse(const Duration(seconds: 6));
      controller.animateTo(2);
      await tester.pumpAndSettle();

      stay = stays.single as FlPageIndexStayEvent;
      expect(stay.name, 'follow');
      expect(stay.duration, const Duration(seconds: 6));
    });

    testWidgets('animateTo 掠过的中间页不算停留', (tester) async {
      final controller = TabController(length: 3, vsync: const TestVSync());
      addTearDown(controller.dispose);
      await pumpApp(tester, home: tabs(controller));

      elapse(const Duration(seconds: 2));
      controller.animateTo(2);
      await tester.pumpAndSettle();

      expect(stays.single.page.name, 'TabBarView_0');

      stays.clear();
      elapse(const Duration(seconds: 1));
      controller.animateTo(0);
      await tester.pumpAndSettle();
      expect(stays.single.page.name, 'TabBarView_2');
      expect(stays.single.duration, const Duration(seconds: 1));
    });

    testWidgets('宿主路由被盖住时子页也结束；dialog 盖住不算', (tester) async {
      final controller = TabController(length: 3, vsync: const TestVSync());
      addTearDown(controller.dispose);
      final nav = await pumpApp(tester, home: tabs(controller));

      elapse(const Duration(seconds: 2));
      unawaited(
        showDialog<void>(
          context: nav.currentContext!,
          builder: (_) => const AlertDialog(content: Text('dialog')),
        ),
      );
      await tester.pumpAndSettle();
      expect(stays, isEmpty);
      nav.currentState!.pop();
      await tester.pumpAndSettle();
      stays.clear(); // dialog 自己的那一次

      elapse(const Duration(seconds: 3));
      unawaited(nav.currentState!.pushNamed('/detail'));
      await tester.pumpAndSettle();

      expect(stays.map((e) => e.page.name).toSet(), <String>{
        '/',
        'TabBarView_0',
      });
      expect(
        stays.every((e) => e.duration == const Duration(seconds: 5)),
        isTrue,
      );
      expect(
        stays.every((e) => e.reason == FlPageStayEndReason.hidden),
        isTrue,
      );

      // 返回后子页重新开始计时。
      stays.clear();
      nav.currentState!.pop();
      await tester.pumpAndSettle();
      stays.clear();
      elapse(const Duration(seconds: 1));
      controller.animateTo(1);
      await tester.pumpAndSettle();
      expect(stays.single.page.name, 'TabBarView_0');
      expect(stays.single.duration, const Duration(seconds: 1));
    });

    testWidgets('所在页面被关闭：子页的停留以 closed 结束', (tester) async {
      final controller = TabController(length: 3, vsync: const TestVSync());
      addTearDown(controller.dispose);
      final nav = GlobalKey<NavigatorState>();
      await tester.pumpWidget(
        MaterialApp(
          navigatorKey: nav,
          navigatorObservers: <NavigatorObserver>[FlRouteObserver()],
          onGenerateRoute: (settings) => MaterialPageRoute<void>(
            settings: settings,
            builder: (_) => settings.name == '/tabs'
                ? tabs(controller)
                : const Scaffold(body: Text('home')),
          ),
        ),
      );
      await tester.pumpAndSettle();
      unawaited(nav.currentState!.pushNamed('/tabs'));
      await tester.pumpAndSettle();
      stays.clear();

      elapse(const Duration(seconds: 9));
      nav.currentState!.pop();
      await tester.pumpAndSettle();

      expect(stays, hasLength(2));
      final pageStay = stays.whereType<FlPageIndexStayEvent>().single;
      expect(pageStay.name, 'TabBarView_0');
      expect(pageStay.duration, const Duration(seconds: 9));
      expect(pageStay.reason, FlPageStayEndReason.closed);
      expect(stays.whereType<FlPageRouteStayEvent>().single.page.name, '/tabs');
    });

    testWidgets('PageView：翻页结束旧页的停留，翻回来是新的一次', (tester) async {
      final controller = PageController();
      addTearDown(controller.dispose);
      await pumpApp(
        tester,
        home: Scaffold(
          body: PageView(
            controller: controller,
            children: FlPageIndexScope.wrapChildren(
              controller: controller,
              names: const <String?>['guide1', 'guide2'],
              children: const <Widget>[Text('p0'), Text('p1')],
            ),
          ),
        ),
      );

      elapse(const Duration(seconds: 2));
      controller.jumpToPage(1);
      await tester.pumpAndSettle();

      expect(stays.single.page.name, 'guide1');
      expect(stays.single.duration, const Duration(seconds: 2));
      expect(stays.single.reason, FlPageStayEndReason.hidden);

      stays.clear();
      elapse(const Duration(seconds: 5));
      unawaited(
        controller.animateToPage(
          0,
          duration: const Duration(milliseconds: 300),
          curve: Curves.ease,
        ),
      );
      await tester.pumpAndSettle();

      final stay = stays.single as FlPageIndexStayEvent;
      expect(stay.name, 'guide2');
      expect(stay.index, 1);
      expect(stay.duration, const Duration(seconds: 5));
      expect(stay.reason, FlPageStayEndReason.hidden);
    });

    testWidgets('IndexedStack：换页当场结束旧页的停留', (tester) async {
      final index = ValueNotifier<int>(0);
      addTearDown(index.dispose);
      final pages = FlPageIndexScope.wrapChildren(
        controller: index,
        names: const <String?>['home', 'mine'],
        children: const <Widget>[Text('home tab'), Text('mine tab')],
      );
      await pumpApp(
        tester,
        home: Scaffold(
          body: ValueListenableBuilder<int>(
            valueListenable: index,
            builder: (_, value, _) =>
                IndexedStack(index: value, children: pages),
          ),
        ),
      );

      elapse(const Duration(seconds: 2));
      index.value = 1;
      await tester.pump();

      expect(stays.single.page.name, 'home');
      expect(stays.single.duration, const Duration(seconds: 2));

      stays.clear();
      elapse(const Duration(seconds: 3));
      index.value = 0;
      await tester.pump();
      expect(stays.single.page.name, 'mine');
      expect(stays.single.duration, const Duration(seconds: 3));
    });

    testWidgets('嵌套容器：外层切走时内层当前页也结束', (tester) async {
      final outer = ValueNotifier<int>(0);
      final inner = TabController(length: 2, vsync: const TestVSync());
      addTearDown(outer.dispose);
      addTearDown(inner.dispose);
      final outerPages = FlPageIndexScope.wrapChildren(
        controller: outer,
        names: const <String?>['home', 'mine'],
        children: <Widget>[
          TabBarView(
            controller: inner,
            children: FlPageIndexScope.wrapChildren(
              controller: inner,
              names: const <String?>['feed', 'hot'],
              children: const <Widget>[Text('feed'), Text('hot')],
            ),
          ),
          const Text('mine tab'),
        ],
      );
      await pumpApp(
        tester,
        home: Scaffold(
          body: ValueListenableBuilder<int>(
            valueListenable: outer,
            builder: (_, value, _) =>
                IndexedStack(index: value, children: outerPages),
          ),
        ),
      );

      elapse(const Duration(seconds: 4));
      outer.value = 1;
      await tester.pump();

      final byName = <String, FlPageIndexStayEvent>{
        for (final e in stays.cast<FlPageIndexStayEvent>()) e.name: e,
      };
      expect(byName.keys.toSet(), <String>{'home', 'feed'});
      expect(byName['home']!.depth, 0);
      expect(byName['feed']!.depth, 1);
      expect(byName['feed']!.path, '/home/feed');
      expect(byName['feed']!.duration, const Duration(seconds: 4));
    });
  });

  group('嵌套 Navigator', () {
    Widget nestedNavigator() => Navigator(
      observers: <NavigatorObserver>[FlRouteObserverProxy()],
      onGenerateRoute: (settings) => MaterialPageRoute<void>(
        settings: const RouteSettings(name: '/inner'),
        builder: (_) => const Text('inner page'),
      ),
    );

    testWidgets('所在的 tab 被切走：栈里的页面结束停留，切回来重新开始', (tester) async {
      final index = ValueNotifier<int>(0);
      addTearDown(index.dispose);
      final pages = FlPageIndexScope.wrapChildren(
        controller: index,
        names: const <String?>['home', 'mine'],
        children: <Widget>[nestedNavigator(), const Text('mine tab')],
      );
      await pumpApp(
        tester,
        home: Scaffold(
          body: ValueListenableBuilder<int>(
            valueListenable: index,
            builder: (_, value, _) =>
                IndexedStack(index: value, children: pages),
          ),
        ),
      );

      elapse(const Duration(seconds: 3));
      index.value = 1;
      await tester.pump();

      expect(stays.map((e) => e.page.name).toSet(), <String>{'home', '/inner'});
      final innerStay = stays.whereType<FlPageRouteStayEvent>().single;
      expect(innerStay.duration, const Duration(seconds: 3));
      expect(innerStay.reason, FlPageStayEndReason.hidden);

      stays.clear();
      index.value = 0;
      await tester.pump();
      stays.clear();
      elapse(const Duration(seconds: 2));
      index.value = 1;
      await tester.pump();
      expect(
        stays.whereType<FlPageRouteStayEvent>().single.duration,
        const Duration(seconds: 2),
      );
    });

    testWidgets('宿主路由被不透明页面盖住：栈里的页面也结束停留', (tester) async {
      final nav = await pumpApp(
        tester,
        home: Scaffold(body: nestedNavigator()),
      );

      elapse(const Duration(seconds: 3));
      unawaited(nav.currentState!.pushNamed('/cover'));
      await tester.pumpAndSettle();

      expect(stays.map((e) => e.page.name).toSet(), <String>{'/', '/inner'});
      expect(
        stays.every((e) => e.reason == FlPageStayEndReason.hidden),
        isTrue,
      );

      // 盖在上面的页面返回后，两层都重新开始计时。
      stays.clear();
      nav.currentState!.pop();
      await tester.pumpAndSettle();
      stays.clear();
      elapse(const Duration(seconds: 2));
      unawaited(nav.currentState!.pushNamed('/cover'));
      await tester.pumpAndSettle();
      expect(stays.map((e) => e.page.name).toSet(), <String>{'/', '/inner'});
      expect(
        stays.every((e) => e.duration == const Duration(seconds: 2)),
        isTrue,
      );
    });

    testWidgets('宿主页面被关闭、整个 Navigator 销毁：栈里的页面以 closed 结束', (tester) async {
      final nav = GlobalKey<NavigatorState>();
      await tester.pumpWidget(
        MaterialApp(
          navigatorKey: nav,
          navigatorObservers: <NavigatorObserver>[FlRouteObserver()],
          onGenerateRoute: (settings) => MaterialPageRoute<void>(
            settings: settings,
            builder: (_) => settings.name == '/host'
                ? Scaffold(body: nestedNavigator())
                : const Scaffold(body: Text('home')),
          ),
        ),
      );
      await tester.pumpAndSettle();
      unawaited(nav.currentState!.pushNamed('/host'));
      await tester.pumpAndSettle();
      stays.clear();

      elapse(const Duration(seconds: 5));
      nav.currentState!.pop();
      await tester.pumpAndSettle();

      final byName = <String?, FlPageStayEvent>{
        for (final e in stays) e.page.name: e,
      };
      expect(byName.keys.toSet(), <String>{'/host', '/inner'});
      expect(byName['/inner']!.reason, FlPageStayEndReason.closed);
      expect(byName['/inner']!.duration, const Duration(seconds: 5));
    });
  });

  group('按类型订阅', () {
    testWidgets('on<T>() 的每一层各收各的；events 里没有停留事件', (tester) async {
      final all = <FlTrackEvent>[];
      final changes = <FlPageEvent>[];
      final routeStays = <FlRouteStayEvent>[];
      final pageStays = <FlPageRouteStayEvent>[];
      final popupStays = <FlPopupRouteStayEvent>[];
      final indexStays = <FlPageIndexStayEvent>[];
      final tracker = FlPageTracker.instance;
      final subscriptions = <StreamSubscription<Object>>[
        tracker.on<FlTrackEvent>().listen(all.add),
        tracker.events.listen(changes.add),
        tracker.on<FlRouteStayEvent>().listen(routeStays.add),
        tracker.on<FlPageRouteStayEvent>().listen(pageStays.add),
        tracker.on<FlPopupRouteStayEvent>().listen(popupStays.add),
        tracker.on<FlPageIndexStayEvent>().listen(indexStays.add),
      ];
      addTearDown(() {
        for (final s in subscriptions) {
          unawaited(s.cancel());
        }
      });

      final controller = TabController(length: 2, vsync: const TestVSync());
      addTearDown(controller.dispose);
      final nav = await pumpApp(
        tester,
        home: Scaffold(
          body: TabBarView(
            controller: controller,
            children: FlPageIndexScope.wrapChildren(
              controller: controller,
              children: const <Widget>[Text('a'), Text('b')],
            ),
          ),
        ),
      );
      for (final list in <List<Object>>[
        all,
        changes,
        routeStays,
        pageStays,
        popupStays,
        indexStays,
      ]) {
        list.clear();
      }

      elapse(const Duration(seconds: 1));
      controller.animateTo(1); // 子页停留 ×1
      await tester.pumpAndSettle();
      unawaited(
        showDialog<void>(
          context: nav.currentContext!,
          builder: (_) => const AlertDialog(content: Text('dialog')),
        ),
      );
      await tester.pumpAndSettle();
      elapse(const Duration(seconds: 1));
      nav.currentState!.pop(); // 弹层停留 ×1
      await tester.pumpAndSettle();
      unawaited(nav.currentState!.pushNamed('/detail')); // 页面、子页停留各 ×1
      await tester.pumpAndSettle();

      expect(indexStays, hasLength(2));
      expect(popupStays, hasLength(1));
      expect(pageStays, hasLength(1));
      expect(routeStays, hasLength(2));
      expect(stays, hasLength(4));
      expect(changes.whereType<FlPageStayEvent>(), isEmpty);
      expect(changes, isNotEmpty);
      expect(all, hasLength(changes.length + stays.length));
    });

    test('包外自己上报的停留：按 route 的类别自动成为页面或弹层事件', () {
      final popup = FlRouteStayEvent(
        route: const FlRouteInfo(kind: FlPageKind.dialog, name: 'smart'),
        duration: const Duration(seconds: 2),
      );
      final page = FlRouteStayEvent(
        route: const FlRouteInfo(kind: FlPageKind.page, name: '/x'),
        duration: const Duration(seconds: 2),
        reason: FlPageStayEndReason.hidden,
      );
      expect(popup, isA<FlPopupRouteStayEvent>());
      expect(popup.reason, FlPageStayEndReason.closed);
      expect(page, isA<FlPageRouteStayEvent>());
      expect(page.endTime.difference(page.startTime), page.duration);
      // toString 写的是固定的类名，混淆构建下也读得懂。
      expect('$popup', 'FlPopupRouteStayEvent(smart, 2000ms, closed)');
      expect('$page', 'FlPageRouteStayEvent(/x, 2000ms, hidden)');
    });

    testWidgets('toMap 只含基础类型，可以直接 JSON 编码', (tester) async {
      final controller = TabController(length: 2, vsync: const TestVSync());
      addTearDown(controller.dispose);
      final nav = await pumpApp(
        tester,
        home: Scaffold(
          body: TabBarView(
            controller: controller,
            children: FlPageIndexScope.wrapChildren(
              controller: controller,
              children: const <Widget>[Text('a'), Text('b')],
            ),
          ),
        ),
      );
      elapse(const Duration(milliseconds: 2500));
      unawaited(nav.currentState!.pushNamed('/detail', arguments: Object()));
      await tester.pumpAndSettle();

      final routeMap = stays.whereType<FlRouteStayEvent>().single.toMap();
      expect(jsonDecode(jsonEncode(routeMap)), <String, Object?>{
        'type': 'routeStay',
        'popup': false,
        // 停留事件里的路由只到路由名，不补当时停着的 tab。
        'page': <String, Object?>{'kind': 'page', 'name': '/', 'path': '/'},
        'durationMs': 2500,
        'startTimeMs': DateTime(2026, 1, 1, 12).millisecondsSinceEpoch,
        'reason': 'hidden',
      });
      final indexMap = stays.whereType<FlPageIndexStayEvent>().single.toMap();
      expect(
        jsonDecode(jsonEncode(indexMap)),
        containsPair('durationMs', 2500),
      );
      expect(indexMap['type'], 'pageIndexStay');
      expect(indexMap['path'], '/TabBarView_0');
    });
  });

  group('开关', () {
    late List<FlPageEvent> changes;
    late StreamSubscription<FlPageEvent> changeSubscription;

    setUp(() {
      changes = <FlPageEvent>[];
      changeSubscription = FlPageTracker.instance.events.listen(changes.add);
    });

    tearDown(() => unawaited(changeSubscription.cancel()));

    test('默认都开', () {
      expect(FlPageTracker.instance.changeEventsEnabled, isTrue);
      expect(FlPageTracker.instance.stayEventsEnabled, isTrue);
    });

    testWidgets('只关切换：路由事件不再发出，停留照常', (tester) async {
      final nav = await pumpApp(tester);
      changes.clear();
      FlPageTracker.instance.changeEventsEnabled = false;

      elapse(const Duration(seconds: 3));
      unawaited(nav.currentState!.pushNamed('/detail'));
      await tester.pumpAndSettle();

      expect(changes, isEmpty);
      expect(stays.single.page.name, '/');
      expect(stays.single.duration, const Duration(seconds: 3));

      // 重新打开：之后的切换照常，关着时发生的那一次不补发。
      FlPageTracker.instance.changeEventsEnabled = true;
      nav.currentState!.pop();
      await tester.pumpAndSettle();

      final change = changes.single as FlPageRouteChangeEvent;
      expect(change.action, FlRouteAction.pop);
      expect(change.route.name, '/detail');
    });

    testWidgets('只关停留：停留不再发出，切换照常，也不为停留调 resolver', (tester) async {
      final nav = await pumpApp(tester);
      changes.clear();
      var resolverCalls = 0;
      FlPageTracker.instance.routeKindResolver = (_) {
        resolverCalls++;
        return null;
      };
      FlPageTracker.instance.stayEventsEnabled = false;

      elapse(const Duration(seconds: 3));
      unawaited(nav.currentState!.pushNamed('/detail'));
      await tester.pumpAndSettle();
      nav.currentState!.pop();
      await tester.pumpAndSettle();

      expect(stays, isEmpty);
      expect(changes.map((e) => (e as FlRouteChangeEvent).action), [
        FlRouteAction.push,
        FlRouteAction.pop,
      ]);
      // 两条切换事件各描述两个路由，停留那边一次都没调。
      expect(resolverCalls, 4);
      FlPageTracker.instance.routeKindResolver = null;
    });

    testWidgets('关停留时进行中的那一次被丢弃，重新打开从那一刻起算', (tester) async {
      final nav = await pumpApp(tester);

      elapse(const Duration(seconds: 3));
      FlPageTracker.instance.stayEventsEnabled = false;
      await tester.pump();
      expect(stays, isEmpty, reason: '关掉不补发事件');

      elapse(const Duration(minutes: 5)); // 关着的这段不计入
      FlPageTracker.instance.stayEventsEnabled = true;
      await tester.pump();
      elapse(const Duration(seconds: 2));
      unawaited(nav.currentState!.pushNamed('/detail'));
      await tester.pumpAndSettle();

      final stay = stays.single;
      expect(stay.page.name, '/');
      expect(stay.duration, const Duration(seconds: 2));
      expect(stay.startTime, DateTime(2026, 1, 1, 12, 5, 3));
    });

    testWidgets('关着时路由栈变了：重新打开后按当前的栈计时', (tester) async {
      final nav = await pumpApp(tester);
      FlPageTracker.instance.stayEventsEnabled = false;

      unawaited(nav.currentState!.pushNamed('/a'));
      await tester.pumpAndSettle();
      unawaited(
        showDialog<void>(
          context: nav.currentContext!,
          routeSettings: const RouteSettings(name: 'confirm'),
          builder: (_) => const AlertDialog(content: Text('dialog')),
        ),
      );
      await tester.pumpAndSettle();
      expect(stays, isEmpty);

      // 打开时栈是 / ← /a ← confirm：/a 与弹层看得见，'/' 被 /a 盖着。
      FlPageTracker.instance.stayEventsEnabled = true;
      await tester.pump();
      elapse(const Duration(seconds: 4));
      unawaited(nav.currentState!.pushNamed('/b'));
      await tester.pumpAndSettle();

      expect(stays.map((e) => e.page.name).toSet(), <String>{'/a', 'confirm'});
      expect(
        stays.every((e) => e.duration == const Duration(seconds: 4)),
        isTrue,
      );
    });

    testWidgets('容器子页同样受停留开关管', (tester) async {
      final index = ValueNotifier<int>(0);
      addTearDown(index.dispose);
      final pages = FlPageIndexScope.wrapChildren(
        controller: index,
        names: const <String?>['home', 'mine'],
        children: const <Widget>[Text('home tab'), Text('mine tab')],
      );
      await pumpApp(
        tester,
        home: Scaffold(
          body: ValueListenableBuilder<int>(
            valueListenable: index,
            builder: (_, value, _) =>
                IndexedStack(index: value, children: pages),
          ),
        ),
      );
      changes.clear();
      FlPageTracker.instance.stayEventsEnabled = false;

      elapse(const Duration(seconds: 2));
      index.value = 1;
      await tester.pump();
      expect(stays, isEmpty);
      expect(changes.single, isA<FlPageIndexChangeEvent>());

      FlPageTracker.instance.stayEventsEnabled = true;
      await tester.pump();
      elapse(const Duration(seconds: 3));
      index.value = 0;
      await tester.pump();

      expect(stays.single.page.name, 'mine');
      expect(stays.single.duration, const Duration(seconds: 3));
    });

    testWidgets('只关切换时容器换页事件也不发', (tester) async {
      final index = ValueNotifier<int>(0);
      addTearDown(index.dispose);
      final pages = FlPageIndexScope.wrapChildren(
        controller: index,
        children: const <Widget>[Text('a'), Text('b')],
      );
      await pumpApp(
        tester,
        home: Scaffold(
          body: ValueListenableBuilder<int>(
            valueListenable: index,
            builder: (_, value, _) =>
                IndexedStack(index: value, children: pages),
          ),
        ),
      );
      changes.clear();
      FlPageTracker.instance.changeEventsEnabled = false;

      elapse(const Duration(seconds: 1));
      index.value = 1;
      await tester.pump();

      expect(changes, isEmpty);
      expect(stays.single, isA<FlPageIndexStayEvent>());
    });

    test('emit 手动发进来的事件也按所属的那一族过开关', () async {
      const route = FlRouteInfo(kind: FlPageKind.dialog, name: 'smart');
      void emitBoth() {
        FlPageTracker.instance
          ..emit(FlRouteChangeEvent(action: FlRouteAction.push, route: route))
          ..emit(
            FlRouteStayEvent(
              route: route,
              duration: const Duration(seconds: 1),
            ),
          );
      }

      FlPageTracker.instance.changeEventsEnabled = false;
      emitBoth();
      await Future<void>.delayed(Duration.zero);
      expect(changes, isEmpty);
      expect(stays, hasLength(1));

      FlPageTracker.instance
        ..changeEventsEnabled = true
        ..stayEventsEnabled = false;
      emitBoth();
      await Future<void>.delayed(Duration.zero);
      expect(changes, hasLength(1));
      expect(stays, hasLength(1));
    });

    testWidgets('两个都关：页面生命周期照常', (tester) async {
      final log = <String>[];
      final nav = await pumpApp(tester, home: _LifecycleProbe(log: log));
      log.clear();
      changes.clear();
      FlPageTracker.instance
        ..changeEventsEnabled = false
        ..stayEventsEnabled = false;

      unawaited(nav.currentState!.pushNamed('/detail'));
      await tester.pumpAndSettle();
      nav.currentState!.pop();
      await tester.pumpAndSettle();

      expect(changes, isEmpty);
      expect(stays, isEmpty);
      expect(log, <String>['pause', 'stop', 'start', 'resume']);
    });
  });

  group('内存', () {
    /// 逼出老年代 GC：反复分配并丢弃大块内存。只能在真实事件循环里跑。
    Future<void> pressure(WidgetTester tester) => tester.runAsync(() async {
      for (var i = 0; i < 40; i++) {
        final junk = List<List<int>>.generate(
          64,
          (_) => List<int>.filled(32 * 1024, i),
        );
        junk.clear();
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
    });

    testWidgets('清栈后被移除的路由能被回收，不会一轮一轮挂成链', (tester) async {
      final nav = await pumpApp(tester);
      Route<dynamic> topRoute() {
        late Route<dynamic> top;
        nav.currentState!.popUntil((route) {
          top = route;
          return true;
        });
        return top;
      }

      // 三轮「走一段流程，然后清栈回首页」：每一轮的新栈底进栈时，正下方都是
      // 上一段流程的栈顶。
      final firstRound = <WeakReference<Route<dynamic>>>[];
      for (var round = 0; round < 3; round++) {
        for (final name in <String>['/a$round', '/b$round', '/c$round']) {
          unawaited(nav.currentState!.pushNamed(name));
          await tester.pumpAndSettle();
          if (round == 0) {
            firstRound.add(WeakReference<Route<dynamic>>(topRoute()));
          }
        }
        unawaited(
          nav.currentState!.pushNamedAndRemoveUntil(
            '/home$round',
            (_) => false,
          ),
        );
        await tester.pumpAndSettle();
      }

      // GC 的时机不由我们定，多给几次机会；泄漏时无论多少次都回收不掉。
      int alive() => firstRound.where((ref) => ref.target != null).length;
      for (var attempt = 0; attempt < 8 && alive() > 0; attempt++) {
        await pressure(tester);
      }
      expect(alive(), 0, reason: '第一轮被清掉的三个路由不该再被任何人抓着');
    });
  });

  group('内存 · 出异常时', () {
    Future<void> pressure(WidgetTester tester) => tester.runAsync(() async {
      for (var i = 0; i < 40; i++) {
        final junk = List<List<int>>.generate(
          64,
          (_) => List<int>.filled(32 * 1024, i),
        );
        junk.clear();
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
    });

    testWidgets('子页销毁时宿主的 removeListener 抛异常：停留照样结束，State 能被回收', (
      tester,
    ) async {
      final show = ValueNotifier<bool>(true);
      addTearDown(show.dispose);
      final firstRound = <WeakReference<Object>>[];
      final errors = <Object>[];

      // 三轮：每轮挂一个 IndexedStack，再把它整个拿掉，拿掉时页码源已经「坏了」。
      for (var round = 0; round < 3; round++) {
        final index = _BrokenOnRemove();
        final pages = FlPageIndexScope.wrapChildren(
          controller: index,
          names: const <String?>['home', 'mine'],
          children: const <Widget>[Text('home tab'), Text('mine tab')],
        );
        show.value = true;
        await pumpApp(
          tester,
          home: Scaffold(
            body: ValueListenableBuilder<bool>(
              valueListenable: show,
              builder: (_, visible, _) => visible
                  ? IndexedStack(index: 0, children: pages)
                  : const Text('gone'),
            ),
          ),
        );
        if (round == 0) {
          firstRound.addAll(
            tester
                .stateList(find.byType(FlPageIndexScope, skipOffstage: false))
                .map(WeakReference<Object>.new),
          );
        }

        elapse(const Duration(seconds: 2));
        index.broken = true;
        errors.addAll(
          await _reportedErrors(() async {
            show.value = false;
            await tester.pump();
          }),
        );
        expect(find.text('gone'), findsOneWidget);
        // 异常被上报而不是逃出 dispose；这一次停留照样结束并发出。
        final stay = stays.whereType<FlPageIndexStayEvent>().single;
        expect(stay.name, 'home');
        expect(stay.duration, const Duration(seconds: 2));
      }
      // 每轮两个子页，各上报一次。
      expect(errors, hasLength(6));
      expect(errors.every((e) => e is StateError), isTrue);
      expect(firstRound, hasLength(2));

      int alive() => firstRound.where((ref) => ref.target != null).length;
      for (var attempt = 0; attempt < 8 && alive() > 0; attempt++) {
        await pressure(tester);
      }
      expect(alive(), 0, reason: '第一轮的两个子页 State 不该再被任何人抓着');
    });
  });

  group('异常隔离', () {
    testWidgets('resolver 抛异常：只丢那一条停留，导航、生命周期、之后的事件都照常', (tester) async {
      final log = <String>[];
      final nav = await pumpApp(tester, home: _LifecycleProbe(log: log));
      log.clear();
      FlPageTracker.instance.routeNameResolver = (_) => null;
      FlPageTracker.instance.routeKindResolver = (_) => throw StateError('x');

      elapse(const Duration(seconds: 1));
      final errors = await _reportedErrors(() async {
        unawaited(nav.currentState!.pushNamed('/detail'));
        await tester.pumpAndSettle();
      });

      // 异常被上报（切换事件一次、停留事件一次），没有往外抛。
      expect(errors, <Matcher>[isStateError, isStateError]);
      // 导航成功，页面生命周期一个不少。
      expect(find.text('page /detail'), findsOneWidget);
      expect(log, <String>['pause', 'stop']);
      expect(stays, isEmpty);

      // resolver 修好之后，后面的停留照常上报，计时没有被打乱。
      FlPageTracker.instance.routeKindResolver = null;
      elapse(const Duration(seconds: 2));
      nav.currentState!.pop();
      await tester.pumpAndSettle();

      expect(log, <String>['pause', 'stop', 'start', 'resume']);
      expect(stays.single.page.name, '/detail');
      expect(stays.single.duration, const Duration(seconds: 2));
    });

    testWidgets('子页销毁时读控制器抛异常：这一次照样结束，句柄不残留', (tester) async {
      final index = _BreakableIndex(0);
      addTearDown(index.dispose);
      final showTabs = ValueNotifier<bool>(true);
      addTearDown(showTabs.dispose);
      final pages = FlPageIndexScope.wrapChildren(
        controller: index,
        names: const <String?>['home', 'mine'],
        children: const <Widget>[Text('home tab'), Text('mine tab')],
      );
      final nav = await pumpApp(
        tester,
        home: Scaffold(
          body: ValueListenableBuilder<bool>(
            valueListenable: showTabs,
            builder: (_, show, _) => show
                ? IndexedStack(index: 0, children: pages)
                : const Text('gone'),
          ),
        ),
      );

      elapse(const Duration(seconds: 4));
      index.broken = true;
      final errors = await _reportedErrors(() async {
        showTabs.value = false;
        await tester.pump();
      });

      expect(errors, <Matcher>[isStateError]);
      expect(find.text('gone'), findsOneWidget);
      final stay = stays.single as FlPageIndexStayEvent;
      expect(stay.name, 'home');
      expect(stay.duration, const Duration(seconds: 4));
      expect(stay.reason, FlPageStayEndReason.closed);

      // 之后的路由事件不会再碰到那个已经销毁的子页。
      stays.clear();
      elapse(const Duration(seconds: 1));
      final later = await _reportedErrors(() async {
        unawaited(nav.currentState!.pushNamed('/detail'));
        await tester.pumpAndSettle();
      });
      expect(later, isEmpty);
      expect(stays.single.page.name, '/');
    });

    testWidgets('解析 Navigator 的外层环境抛异常：路由照样登记，停留照常', (tester) async {
      final registry = FlNavigatorScopes.instance;
      final original = registry.scopeLookup;
      addTearDown(() => registry.scopeLookup = original);
      registry.scopeLookup = (_) => throw StateError('lookup failed');

      late GlobalKey<NavigatorState> nav;
      final errors = await _reportedErrors(() async {
        nav = await pumpApp(tester);
        elapse(const Duration(seconds: 3));
        unawaited(nav.currentState!.pushNamed('/a'));
        await tester.pumpAndSettle();
        elapse(const Duration(seconds: 2));
        unawaited(nav.currentState!.pushReplacementNamed('/b'));
        await tester.pumpAndSettle();
      });

      // 每次路由事件都会重试解析、各上报一次，但都没有外溢。
      expect(errors, isNotEmpty);
      expect(errors.every((e) => e is StateError), isTrue);
      expect(find.text('page /b'), findsOneWidget);
      // 首页被 /a 盖住（3 秒），/a 被换掉（2 秒）：两条都在。
      expect(stays.map((e) => (e.page.name, e.duration, e.reason)), [
        ('/', const Duration(seconds: 3), FlPageStayEndReason.hidden),
        ('/a', const Duration(seconds: 2), FlPageStayEndReason.closed),
      ]);
    });

    testWidgets('没有订阅者时不调 resolver、不构造事件，计时照常', (tester) async {
      unawaited(subscription.cancel());
      var resolverCalls = 0;
      final nav = await pumpApp(tester);
      FlPageTracker.instance.routeKindResolver = (_) {
        resolverCalls++;
        return null;
      };

      elapse(const Duration(seconds: 3));
      unawaited(nav.currentState!.pushNamed('/detail'));
      await tester.pumpAndSettle();
      expect(resolverCalls, 0);

      // 中途才订阅：/detail 的停留是从它 push 那一刻算的。
      final late = <FlPageStayEvent>[];
      final sub = FlPageTracker.instance.on<FlPageStayEvent>().listen(late.add);
      addTearDown(sub.cancel);
      elapse(const Duration(seconds: 4));
      nav.currentState!.pop();
      await tester.pumpAndSettle();

      expect(late.single.page.name, '/detail');
      expect(late.single.duration, const Duration(seconds: 4));
    });
  });
}

/// 一个可以「弄坏」的页码源：[broken] 之后读 `value` 就抛异常，模拟宿主自己
/// 实现的 `ValueListenable<int>` 在销毁阶段不再可读。
class _BreakableIndex extends ValueNotifier<int> {
  _BreakableIndex(super.value);

  bool broken = false;

  @override
  int get value => broken ? throw StateError('index is gone') : super.value;
}

/// 宿主自己实现的页码源：[broken] 之后 `removeListener` 抛异常，模拟宿主先一步
/// 拆掉了自己的东西。
class _BrokenOnRemove implements ValueListenable<int> {
  final ValueNotifier<int> _inner = ValueNotifier<int>(0);

  bool broken = false;

  @override
  int get value => _inner.value;

  @override
  void addListener(VoidCallback listener) => _inner.addListener(listener);

  @override
  void removeListener(VoidCallback listener) {
    if (broken) {
      throw StateError('removeListener after host teardown');
    }
    _inner.removeListener(listener);
  }
}

/// 记录自己的生命周期，用来确认停留计时出问题时它不受影响。
class _LifecycleProbe extends StatefulWidget {
  const _LifecycleProbe({required this.log});

  final List<String> log;

  @override
  State<_LifecycleProbe> createState() => _LifecycleProbeState();
}

class _LifecycleProbeState extends State<_LifecycleProbe>
    with FlPageLifecycleMixin {
  @override
  void onPageStart() => widget.log.add('start');

  @override
  void onPageResume() => widget.log.add('resume');

  @override
  void onPagePause() => widget.log.add('pause');

  @override
  void onPageStop() => widget.log.add('stop');

  @override
  Widget build(BuildContext context) => const Scaffold(body: Text('home'));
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
