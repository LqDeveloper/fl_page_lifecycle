import 'package:flutter/material.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:fl_page_lifecycle/fl_page_lifecycle.dart';

/// 不开 `observePageIndex`（只读模式）时的约定：页码、页名能读，可见性按路由走，
/// `onPageIndexChanged` 不发。开关打开时同一个场景会发，作为对照。
void main() {
  final log = <String>[];

  setUp(log.clear);

  Future<PageController> pumpPages(WidgetTester tester, bool observe) async {
    // viewportFraction 0.5：翻到第 1 页时第 0 页仍在屏幕上，不会被回收，
    // 两页都能收到这一次换页。
    final controller = PageController(viewportFraction: 0.5);
    addTearDown(controller.dispose);
    await tester.pumpWidget(
      MaterialApp(
        navigatorObservers: <NavigatorObserver>[FlRouteObserver()],
        home: PageView(
          controller: controller,
          children: FlPageIndexScope.wrapChildren(
            controller: controller,
            children: <Widget>[
              _Page('p0', log, observe: observe),
              _Page('p1', log, observe: observe),
              _Page('p2', log, observe: observe),
            ],
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    return controller;
  }

  testWidgets('只读模式：读得到页码，按路由可见，换页不发 onPageIndexChanged', (tester) async {
    final controller = await pumpPages(tester, false);

    final p1 = tester.state<_PageState>(
      find.byWidgetPredicate((w) => w is _Page && w.name == 'p1'),
    );
    expect(p1.isInPageScope, isTrue);
    expect(p1.pageIndex, 1);
    // 不按页码驱动：不是当前页也照样 start 了。
    expect(p1.isPageAppeared, isTrue);
    log.clear();

    controller.jumpToPage(1);
    await tester.pumpAndSettle();

    expect(log, isEmpty);
    expect(p1.currentPageIndex, 1);
  });

  testWidgets('对照：开关打开时同一个场景两页都收到 (0, 1)', (tester) async {
    final controller = await pumpPages(tester, true);
    log.clear();

    controller.jumpToPage(1);
    await tester.pumpAndSettle();

    expect(log.where((e) => e.contains('index')), <String>[
      'p0:index:0->1',
      'p1:index:0->1',
    ]);
  });
}

class _Page extends StatefulWidget {
  const _Page(this.name, this.log, {required this.observe});

  final String name;
  final List<String> log;
  final bool observe;

  @override
  State<_Page> createState() => _PageState();
}

class _PageState extends State<_Page> with FlPageLifecycleMixin {
  @override
  bool get observePageIndex => widget.observe;

  @override
  void onPageIndexChanged(int from, int to) =>
      widget.log.add('${widget.name}:index:$from->$to');

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}
