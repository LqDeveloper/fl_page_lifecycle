import 'dart:async';

import 'package:flutter/material.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:fl_page_lifecycle/fl_page_lifecycle.dart';

void main() {
  // FlLifecycleManager is a process-wide singleton, so every test has to hand
  // it back in a quiet state or it leaks a WidgetsBinding observer into the
  // next one.
  tearDown(FlLifecycleManager.instance.cancel);

  /// Drives a real lifecycle transition through the binding, so the manager
  /// only observes it while it is actually registered.
  ///
  /// `tester.idle()` — not `pumpEventQueue()` — flushes the broadcast stream's
  /// delivery microtasks: inside `testWidgets` the clock is faked, and
  /// `pumpEventQueue` waits on real timers that never fire, hanging the test.
  Future<void> dispatch(WidgetTester tester, AppLifecycleState state) async {
    tester.binding.handleAppLifecycleStateChanged(state);
    await tester.idle();
  }

  testWidgets('an existing subscription survives cancel() + listen()', (
    tester,
  ) async {
    final manager = FlLifecycleManager.instance;
    final foreground = <bool>[];
    final states = <AppLifecycleState>[];

    final subF = manager.stream.listen(foreground.add);
    final subL = manager.lifecycle.listen(states.add);
    addTearDown(subF.cancel);
    addTearDown(subL.cancel);
    // Drain anything pending before the assertions below.
    await tester.idle();

    manager.cancel();
    manager.listen();
    await tester.idle();
    foreground.clear();
    states.clear();

    await dispatch(tester, AppLifecycleState.paused);

    // Before the fix, cancel() closed both controllers; these two subscribers
    // were silently dead from that point on, and re-listen() built fresh
    // controllers they were never migrated to.
    expect(foreground, <bool>[false]);
    expect(states, <AppLifecycleState>[AppLifecycleState.paused]);
  });

  testWidgets('cancel() + listen() does not replay a foreground event', (
    tester,
  ) async {
    final manager = FlLifecycleManager.instance;
    final foreground = <bool>[];
    final sub = manager.stream.listen(foreground.add);
    addTearDown(sub.cancel);
    // Make the resumed state explicit, so the test does not depend on which
    // case ran before it.
    await dispatch(tester, AppLifecycleState.resumed);
    foreground.clear();

    manager.cancel();
    manager.listen();
    await tester.idle();

    // The app never left the foreground, and this subscriber was listening the
    // whole time — it must not be told the app came back. cancel() used to
    // reset _hasEverSentForeground, which made the next listen() replay a
    // foreground event to everyone still attached.
    expect(foreground, isEmpty);
  });

  testWidgets('cancel() stops forwarding until listen() is called again', (
    tester,
  ) async {
    final manager = FlLifecycleManager.instance;
    final foreground = <bool>[];
    final sub = manager.stream.listen(foreground.add);
    addTearDown(sub.cancel);
    await tester.idle();
    foreground.clear();

    manager.cancel();
    await dispatch(tester, AppLifecycleState.paused);
    // Observer removed: nothing should come through.
    expect(foreground, isEmpty);

    manager.listen();
    await dispatch(tester, AppLifecycleState.paused);
    expect(foreground, <bool>[false]);
  });

  testWidgets('paused then resumed reports a real foreground transition', (
    tester,
  ) async {
    final manager = FlLifecycleManager.instance;
    final foreground = <bool>[];
    final sub = manager.stream.listen(foreground.add);
    addTearDown(sub.cancel);
    await tester.idle();
    foreground.clear();

    await dispatch(tester, AppLifecycleState.paused);
    await dispatch(tester, AppLifecycleState.resumed);

    expect(foreground, <bool>[false, true]);
  });

  testWidgets('an inactive to resumed blip is not a foreground transition', (
    tester,
  ) async {
    final manager = FlLifecycleManager.instance;
    final foreground = <bool>[];
    final sub = manager.stream.listen(foreground.add);
    addTearDown(sub.cancel);
    await tester.idle();

    // Burn the cold-start slot first: _hasEverSentForeground has to be set,
    // otherwise the resumed below counts as the initial foreground event.
    await dispatch(tester, AppLifecycleState.resumed);
    foreground.clear();

    await dispatch(tester, AppLifecycleState.inactive);
    await dispatch(tester, AppLifecycleState.resumed);

    // Phone call, notification shade, app switcher: the app never left.
    expect(foreground, isEmpty);
  });

  testWidgets('subscribing while already resumed emits no foreground event', (
    tester,
  ) async {
    // The app has been in the foreground for a while and nobody has subscribed
    // yet (tearDown cancelled the manager).
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.idle();

    final manager = FlLifecycleManager.instance;
    final foreground = <bool>[];
    final sub = manager.stream.listen(foreground.add);
    addTearDown(sub.cancel);
    await tester.idle();

    // listen() used to replay foreground=true to the first subscriber of the
    // process, however late it arrived — a page opened minutes after launch
    // was told the app had just come back.
    expect(foreground, isEmpty);

    // A real round trip is still reported.
    await dispatch(tester, AppLifecycleState.paused);
    await dispatch(tester, AppLifecycleState.resumed);
    expect(foreground, <bool>[false, true]);
  });

  group('读 getter 没有副作用，真正订阅才开始转发', () {
    testWidgets('cancel() 之后只读 getter、不订阅：转发不会被悄悄恢复', (tester) async {
      final manager = FlLifecycleManager.instance;
      final foreground = <bool>[];
      final sub = manager.stream.listen(foreground.add);
      addTearDown(sub.cancel);
      await dispatch(tester, AppLifecycleState.resumed);
      foreground.clear();

      manager.cancel();
      // 别处只是读了一下属性。
      expect(manager.stream.isBroadcast, isTrue);
      expect(manager.lifecycle.isBroadcast, isTrue);
      await dispatch(tester, AppLifecycleState.paused);

      expect(foreground, isEmpty);
    });

    testWidgets('cancel() 之后有新的订阅：转发恢复，旧订阅者也重新收到事件', (tester) async {
      final manager = FlLifecycleManager.instance;
      final before = <bool>[];
      final sub = manager.stream.listen(before.add);
      addTearDown(sub.cancel);
      await dispatch(tester, AppLifecycleState.resumed);
      manager.cancel();
      before.clear();

      final after = <AppLifecycleState>[];
      final sub2 = manager.lifecycle.listen(after.add);
      addTearDown(sub2.cancel);
      await dispatch(tester, AppLifecycleState.paused);

      expect(before, <bool>[false]);
      expect(after, <AppLifecycleState>[AppLifecycleState.paused]);
    });

    testWidgets('多个订阅者各自收到同一份事件，取消一个不影响其他', (tester) async {
      final manager = FlLifecycleManager.instance;
      final a = <bool>[];
      final b = <bool>[];
      final subA = manager.stream.listen(a.add);
      final subB = manager.stream.listen(b.add);
      addTearDown(subB.cancel);
      await dispatch(tester, AppLifecycleState.resumed);
      a.clear();
      b.clear();

      unawaited(subA.cancel());
      await tester.idle();
      await dispatch(tester, AppLifecycleState.paused);

      expect(a, isEmpty);
      expect(b, <bool>[false]);
    });
  });
}
