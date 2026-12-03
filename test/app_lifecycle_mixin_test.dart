import 'package:flutter/material.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:fl_page_lifecycle/fl_page_lifecycle.dart';

/// `FlAppLifecycleMixin` 与 `FlPageLifecycleMixin`（打开 `observeAppLifecycle`）
/// 的 App 回调对齐：同名、同时机，换用 mixin 不用改回调。
void main() {
  final log = <String>[];

  setUp(() {
    log.clear();
    FlLifecycleManager.instance.listen();
  });

  tearDown(FlLifecycleManager.instance.cancel);

  Future<void> moveTo(WidgetTester tester, AppLifecycleState state) async {
    tester.binding.handleAppLifecycleStateChanged(state);
    await tester.pump();
  }

  /// 两个 mixin 在同一串状态变化下收到的原始状态回调（不含前后台那条流——它和
  /// 原始状态是两条流，彼此的先后不作保证）。
  List<String> raw(String prefix) => log
      .where(
        (e) => e.startsWith(prefix) && !e.endsWith(':fg') && !e.endsWith(':bg'),
      )
      .map((e) => e.substring(prefix.length))
      .toList();

  testWidgets('细分回调与 FlPageLifecycleMixin 一致，且先于 appLifecycleChanged', (
    tester,
  ) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Column(children: <Widget>[_AppOnly(log), _FullPage(log)]),
      ),
    );
    await tester.pumpAndSettle();
    log.clear();

    for (final state in <AppLifecycleState>[
      AppLifecycleState.inactive,
      AppLifecycleState.hidden,
      AppLifecycleState.paused,
      AppLifecycleState.hidden,
      AppLifecycleState.inactive,
      AppLifecycleState.resumed,
    ]) {
      await moveTo(tester, state);
    }

    expect(raw('app:'), <String>[
      'inactive',
      'raw:inactive',
      // hidden 只有原始回调，没有细分回调——两个 mixin 同一个决定。
      'raw:hidden',
      'pause',
      'raw:paused',
      'raw:hidden',
      'inactive',
      'raw:inactive',
      'resume',
      'raw:resumed',
    ]);
    expect(raw('full:'), raw('app:'));
    // 过滤后的前后台事件两边都有，且各一次。
    expect(log.where((e) => e == 'app:bg' || e == 'app:fg'), <String>[
      'app:bg',
      'app:fg',
    ]);
    expect(log.where((e) => e == 'full:bg' || e == 'full:fg'), <String>[
      'full:bg',
      'full:fg',
    ]);
  });

  testWidgets('appLifecycleChanged 覆写不调 super、还抛异常：细分回调照常发出', (tester) async {
    await tester.pumpWidget(MaterialApp(home: _AppOnly(log, boomOnRaw: true)));
    log.clear();

    await moveTo(tester, AppLifecycleState.inactive);

    expect(tester.takeException(), isStateError);
    expect(raw('app:'), <String>['inactive', 'raw:inactive']);
  });

  testWidgets('细分回调抛异常：appLifecycleChanged 照常发出', (tester) async {
    await tester.pumpWidget(
      MaterialApp(home: _AppOnly(log, boomOnInactive: true)),
    );
    log.clear();

    await moveTo(tester, AppLifecycleState.inactive);

    expect(tester.takeException(), isStateError);
    expect(raw('app:'), <String>['inactive', 'raw:inactive']);
  });
}

class _AppOnly extends StatefulWidget {
  const _AppOnly(
    this.log, {
    this.boomOnRaw = false,
    this.boomOnInactive = false,
  });

  final List<String> log;
  final bool boomOnRaw;
  final bool boomOnInactive;

  @override
  State<_AppOnly> createState() => _AppOnlyState();
}

class _AppOnlyState extends State<_AppOnly> with FlAppLifecycleMixin {
  @override
  void onAppForeground() => widget.log.add('app:fg');

  @override
  void onAppBackground() => widget.log.add('app:bg');

  @override
  void onAppResume() => widget.log.add('app:resume');

  @override
  void onAppInactive() {
    widget.log.add('app:inactive');
    if (widget.boomOnInactive) {
      throw StateError('boom-inactive');
    }
  }

  @override
  void onAppPause() => widget.log.add('app:pause');

  @override
  void appLifecycleChanged(AppLifecycleState state) {
    widget.log.add('app:raw:${state.name}');
    if (widget.boomOnRaw) {
      throw StateError('boom-raw');
    }
  }

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}

class _FullPage extends StatefulWidget {
  const _FullPage(this.log);

  final List<String> log;

  @override
  State<_FullPage> createState() => _FullPageState();
}

class _FullPageState extends State<_FullPage> with FlPageLifecycleMixin {
  @override
  bool get observeAppLifecycle => true;

  @override
  void onAppForeground() => widget.log.add('full:fg');

  @override
  void onAppBackground() => widget.log.add('full:bg');

  @override
  void onAppResume() => widget.log.add('full:resume');

  @override
  void onAppInactive() => widget.log.add('full:inactive');

  @override
  void onAppPause() => widget.log.add('full:pause');

  @override
  void appLifecycleChanged(AppLifecycleState state) {
    super.appLifecycleChanged(state);
    widget.log.add('full:raw:${state.name}');
  }

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}
