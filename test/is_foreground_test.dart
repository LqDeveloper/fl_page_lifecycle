import 'package:flutter/material.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:fl_page_lifecycle/fl_page_lifecycle.dart';

/// `FlLifecycleManager.isForeground` 的契约：它读的是引擎上报的状态，
/// 引擎还没上报过时按「不在前台」处理。
///
/// 单独成文件：生命周期状态挂在 binding 上，会跨用例残留。
void main() {
  testWidgets('引擎尚未上报状态时为 false，上报 resumed 后为 true', (tester) async {
    expect(
      WidgetsBinding.instance.lifecycleState,
      isNull,
      reason: 'widget 测试的 binding 默认不上报生命周期状态',
    );
    expect(FlLifecycleManager.instance.isForeground, isFalse);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    expect(FlLifecycleManager.instance.isForeground, isTrue);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    expect(FlLifecycleManager.instance.isForeground, isFalse);

    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
  });
}
