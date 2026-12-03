import 'dart:async';

import 'package:flutter/material.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:fl_page_lifecycle/fl_page_lifecycle.dart';

/// Records which template callback [FlPageControllerMixin] dispatched to.
class _Probe with FlPageControllerMixin {
  final List<String> fired = <String>[];

  @override
  void onPageInit() => fired.add('onPageInit');

  @override
  void onPageContextReady(BuildContext? context) =>
      fired.add('onPageContextReady');

  @override
  void onPagePostFrame() => fired.add('onPagePostFrame');

  @override
  void onPageReassemble() => fired.add('onPageReassemble');

  @override
  void onPageStart() => fired.add('onPageStart');

  @override
  void onPageResume() => fired.add('onPageResume');

  @override
  void onPageEnterAnimationStart() => fired.add('onPageEnterAnimationStart');

  @override
  void onPageEnterAnimationEnd() => fired.add('onPageEnterAnimationEnd');

  @override
  void onPagePause() => fired.add('onPagePause');

  @override
  void onPageStop() => fired.add('onPageStop');

  @override
  void onPageLeaveAnimationStart() => fired.add('onPageLeaveAnimationStart');

  @override
  void onPageLeaveAnimationEnd() => fired.add('onPageLeaveAnimationEnd');

  @override
  void onPageDispose() => fired.add('onPageDispose');

  @override
  void onAppResume() => fired.add('onAppResume');

  @override
  void onAppInactive() => fired.add('onAppInactive');

  @override
  void onAppPause() => fired.add('onAppPause');

  @override
  void onAppForeground() => fired.add('onAppForeground');

  @override
  void onAppBackground() => fired.add('onAppBackground');
}

void main() {
  group('FlPageControllerMixin.onLifecycleChanged', () {
    // FlPageLifecycleMixin, FlPageControllerMixin, FlPageRouteMixin and
    // FlAnimationLifecycleMixin each declare their own copy of this callback
    // surface on purpose — their idempotency contracts differ, so merging them
    // behind one base class would flatten three different guarantees into one.
    //
    // The cost of keeping them separate is that adding a lifecycle event means
    // touching several files. The 18-arm switch here is where a copy-paste slip
    // hides: two arms calling the same callback compiles fine and silently
    // drops an event. That is what this test pins down.
    test(
      'dispatches every FlLifecycleState to exactly one distinct callback',
      () {
        final mapping = <FlLifecycleState, String>{};

        for (final state in FlLifecycleState.values) {
          final probe = _Probe();
          probe.onLifecycleChanged(state);
          expect(
            probe.fired,
            hasLength(1),
            reason: '$state must reach exactly one template callback',
          );
          mapping[state] = probe.fired.single;
        }

        // A callback reached from two different states means one of them was
        // wired to the wrong arm.
        expect(
          mapping.values.toSet(),
          hasLength(FlLifecycleState.values.length),
          reason: 'two states share a callback: $mapping',
        );
      },
    );

    test('caches the last received state', () {
      final probe = _Probe();
      expect(probe.lifecycleState, FlLifecycleState.onPageInit);

      probe.onLifecycleChanged(FlLifecycleState.onPageResume);
      expect(probe.lifecycleState, FlLifecycleState.onPageResume);
      expect(probe.isPageResume, isTrue);
      expect(probe.isPagePause, isFalse);

      probe.onLifecycleChanged(FlLifecycleState.onPagePause);
      expect(probe.isPagePause, isTrue);
      expect(probe.isPageResume, isFalse);
    });

    test('setupRouteInfo exposes the route name and arguments', () {
      final probe = _Probe();
      expect(probe.routeName, isNull);
      expect(probe.arguments, isNull);

      probe.setupRouteInfo('/detail', <String, String>{'id': '7'});

      expect(probe.routeName, '/detail');
      expect(probe.arguments, <String, String>{'id': '7'});
    });
  });

  group('FlPageControllerMixin 页面状态', () {
    test('转场动画与 App 事件不改变 isPageResume / isPagePause', () {
      final probe = _Probe();
      probe.onLifecycleChanged(FlLifecycleState.onPageStart);
      probe.onLifecycleChanged(FlLifecycleState.onPageResume);

      for (final state in <FlLifecycleState>[
        FlLifecycleState.onPageEnterAnimationEnd,
        FlLifecycleState.onAppInactive,
        FlLifecycleState.onAppResume,
        FlLifecycleState.onPageLeaveAnimationStart,
      ]) {
        probe.onLifecycleChanged(state);
        expect(probe.isPageResume, isTrue, reason: '$state 不该改变页面状态');
        expect(probe.isPagePause, isFalse, reason: '$state 不该改变页面状态');
      }
      expect(probe.lifecycleState, FlLifecycleState.onPageLeaveAnimationStart);
    });

    test('stop 与 dispose 把两个状态都清掉', () {
      for (final last in <FlLifecycleState>[
        FlLifecycleState.onPageStop,
        FlLifecycleState.onPageDispose,
      ]) {
        final probe = _Probe();
        probe.onLifecycleChanged(FlLifecycleState.onPageResume);
        probe.onLifecycleChanged(FlLifecycleState.onPagePause);
        probe.onLifecycleChanged(last);

        expect(probe.isPageResume, isFalse, reason: '$last');
        expect(probe.isPagePause, isFalse, reason: '$last');
      }
    });

    test('回调里读到的是新状态', () {
      final probe = _StateReader();
      probe.onLifecycleChanged(FlLifecycleState.onPageResume);
      probe.onLifecycleChanged(FlLifecycleState.onPagePause);

      expect(probe.seen, <String>['resume:true', 'pause:true']);
    });

    testWidgets('页面 push 进来后为 resume，弹窗盖住为 pause，关掉弹窗回到 resume', (
      tester,
    ) async {
      final nav = GlobalKey<NavigatorState>();
      final controller = _Probe();
      await tester.pumpWidget(
        MaterialApp(
          navigatorKey: nav,
          navigatorObservers: <NavigatorObserver>[FlRouteObserver.instance],
          home: const SizedBox.shrink(),
        ),
      );

      nav.currentState!.push(
        MaterialPageRoute<void>(builder: (_) => _ForwardingPage(controller)),
      );
      await tester.pumpAndSettle();
      // 改之前这里是 false：最后一个事件是 onPageEnterAnimationEnd。
      expect(
        controller.lifecycleState,
        FlLifecycleState.onPageEnterAnimationEnd,
      );
      expect(controller.isPageResume, isTrue);
      expect(controller.isPagePause, isFalse);

      final dialogContext = tester.element(find.byType(_ForwardingPage));
      unawaited(
        showDialog<void>(
          context: dialogContext,
          builder: (_) => const SizedBox.shrink(),
        ),
      );
      await tester.pumpAndSettle();
      expect(controller.isPageResume, isFalse);
      expect(controller.isPagePause, isTrue);

      nav.currentState!.pop();
      await tester.pumpAndSettle();
      expect(controller.isPageResume, isTrue);
      expect(controller.isPagePause, isFalse);
    });
  });
}

class _StateReader with FlPageControllerMixin {
  final List<String> seen = <String>[];

  @override
  void onPageResume() => seen.add('resume:$isPageResume');

  @override
  void onPagePause() => seen.add('pause:$isPagePause');
}

class _ForwardingPage extends StatefulWidget {
  const _ForwardingPage(this.controller);

  final FlPageControllerMixin controller;

  @override
  State<_ForwardingPage> createState() => _ForwardingPageState();
}

class _ForwardingPageState extends State<_ForwardingPage>
    with FlPageLifecycleMixin {
  @override
  void onLifecycleStateChanged(FlLifecycleState state) {
    super.onLifecycleStateChanged(state);
    widget.controller.onLifecycleChanged(state, context: context);
  }

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}
