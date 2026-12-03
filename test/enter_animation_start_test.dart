import 'dart:async';

import 'package:flutter/material.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:fl_page_lifecycle/fl_page_lifecycle.dart';

/// 锁住 `onPageEnterAnimationStart` 在首次入场时「收得到 / 收不到」的边界，
/// 即 `FlLifecycleState.onPageEnterAnimationStart` 文档里写的那两种情况。
///
/// 这是 Flutter 内部时序（Hero 的屏幕外布局帧）带来的结果，不是本库的契约。
/// 哪天这里失败了，多半是 Flutter 改了时序：请同步更新那段文档，而不是改实现。
void main() {
  testWidgets('根 Navigator（有 HeroController）上的普通页面：首次入场收得到，早于 postFrame', (
    tester,
  ) async {
    final nav = GlobalKey<NavigatorState>();
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: nav,
        navigatorObservers: [FlRouteObserver.instance],
        home: const SizedBox.shrink(),
      ),
    );
    final log = <String>[];

    nav.currentState!.push(MaterialPageRoute<void>(builder: (_) => _Page(log)));
    await tester.pumpAndSettle();

    expect(log, <String>[
      'contextReady',
      'enterStart',
      'postFrame',
      'start',
      'resume',
      'enterEnd',
    ]);
  });

  testWidgets('dialog：首次入场收不到 enterStart，enterEnd 照常', (tester) async {
    final nav = GlobalKey<NavigatorState>();
    await tester.pumpWidget(
      MaterialApp(
        navigatorKey: nav,
        navigatorObservers: [FlRouteObserver.instance],
        home: const SizedBox.shrink(),
      ),
    );
    final log = <String>[];

    unawaited(
      showDialog<void>(
        context: nav.currentContext!,
        builder: (_) => _Page(log),
      ),
    );
    await tester.pumpAndSettle();

    expect(log, isNot(contains('enterStart')));
    expect(log, contains('enterEnd'));
  });

  testWidgets('没有 HeroController 的嵌套 Navigator：首次入场收不到 enterStart', (
    tester,
  ) async {
    final nav = GlobalKey<NavigatorState>();
    await tester.pumpWidget(
      MaterialApp(
        home: Navigator(
          key: nav,
          observers: [FlRouteObserverProxy()],
          onGenerateRoute: (_) =>
              MaterialPageRoute<void>(builder: (_) => const SizedBox.shrink()),
        ),
      ),
    );
    final log = <String>[];

    nav.currentState!.push(MaterialPageRoute<void>(builder: (_) => _Page(log)));
    await tester.pumpAndSettle();

    expect(log, isNot(contains('enterStart')));
    expect(log, contains('enterEnd'));
  });
}

class _Page extends StatefulWidget {
  const _Page(this.log);

  final List<String> log;

  @override
  State<_Page> createState() => _PageState();
}

class _PageState extends State<_Page> with FlPageLifecycleMixin {
  @override
  void onPageContextReady(String? routeName, Object? arguments) =>
      widget.log.add('contextReady');

  @override
  void onPageEnterAnimationStart() => widget.log.add('enterStart');

  @override
  void onPagePostFrame() => widget.log.add('postFrame');

  @override
  void onPageStart() => widget.log.add('start');

  @override
  void onPageResume() => widget.log.add('resume');

  @override
  void onPageEnterAnimationEnd() => widget.log.add('enterEnd');

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}
