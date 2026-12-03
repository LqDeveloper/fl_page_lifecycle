import 'package:flutter/material.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:fl_page_lifecycle/fl_page_lifecycle.dart';

void main() {
  group('FlPageIndexScope', () {
    testWidgets('builds with a zero-length TabController without throwing', (
      tester,
    ) async {
      final controller = TabController(length: 0, vsync: const TestVSync());
      addTearDown(controller.dispose);

      // The wrap helpers generate no Scope for an empty child list, but the
      // constructor is public and tabs loaded on demand start out empty.
      await tester.pumpWidget(
        MaterialApp(
          home: FlPageIndexScope(
            pageIndex: 0,
            controller: controller,
            child: const SizedBox.shrink(),
          ),
        ),
      );

      expect(tester.takeException(), isNull);
    });

    testWidgets('tracks the selected tab of a normal TabController', (
      tester,
    ) async {
      final controller = TabController(length: 3, vsync: const TestVSync());
      addTearDown(controller.dispose);
      final probes = <int, _ProbeState>{};

      await tester.pumpWidget(
        MaterialApp(
          navigatorObservers: [FlRouteObserver()],
          home: TabBarView(
            controller: controller,
            children: FlPageIndexScope.wrapChildren(
              controller: controller,
              children: <Widget>[
                for (var i = 0; i < 3; i++)
                  _Probe(onState: (state) => probes[i] = state),
              ],
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(probes[0]!.currentPageIndex, 0);

      controller.animateTo(2);
      await tester.pumpAndSettle();

      expect(probes[2]!.currentPageIndex, 2);
      expect(tester.takeException(), isNull);
    });
  });
}

/// 混入主 mixin 的子页，用来从外部读它看到的页码。
class _Probe extends StatefulWidget {
  const _Probe({required this.onState});

  final void Function(_ProbeState state) onState;

  @override
  State<_Probe> createState() => _ProbeState();
}

class _ProbeState extends State<_Probe> with FlPageLifecycleMixin {
  @override
  bool get observePageIndex => true;

  @override
  void initState() {
    super.initState();
    widget.onState(this);
  }

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}
