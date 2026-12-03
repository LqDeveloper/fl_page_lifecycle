import 'package:flutter_test/flutter_test.dart';

import 'package:fl_page_lifecycle/src/delegate/fl_page_visibility_state.dart';

/// `FlPageVisibilityState` 里「宿主离开树」那几步的规则。两个页面 mixin 都靠它，
/// 规则改了这里先失败，而不是等某个 mixin 的时序测试碰巧撞上。
void main() {
  late List<String> log;
  late FlPageVisibilityState state;

  setUp(() {
    log = <String>[];
    state = FlPageVisibilityState(
      onStart: () => log.add('start:${state.isDispatchingDetached}'),
      onResume: () => log.add('resume:${state.isDispatchingDetached}'),
      onPause: () => log.add('pause:${state.isDispatchingDetached}'),
      onStop: () => log.add('stop:${state.isDispatchingDetached}'),
      isCovered: () => false,
    );
  });

  test('deactivate：补发 pause / stop，且分发期间 isDispatchingDetached 为 true', () {
    state.start();
    log.clear();

    state.deactivate();

    expect(log, <String>['pause:true', 'stop:true']);
    expect(state.isDispatchingDetached, isFalse);
    expect(state.isDetached, isTrue);
  });

  test('摘下期间 start 被忽略，activate 之后恢复', () {
    state.deactivate();
    state.start();
    expect(log, isEmpty);

    state.activate();
    state.start();
    expect(log, <String>['start:false', 'resume:false']);
  });

  test('markDisposed 之后 start 被忽略，activate 也解不开', () {
    state.markDisposed();
    state.activate();
    state.start();

    expect(log, isEmpty);
    expect(state.isDisposed, isTrue);
    expect(state.isDetached, isTrue);
  });

  test('runDetached：抛异常照常上抛，标志复位；嵌套调用不提前复位', () {
    expect(
      () => state.runDetached(() => throw StateError('boom')),
      throwsStateError,
    );
    expect(state.isDispatchingDetached, isFalse);

    state.runDetached(() {
      state.runDetached(() {});
      expect(state.isDispatchingDetached, isTrue);
    });
    expect(state.isDispatchingDetached, isFalse);
  });
}
