import 'dart:async';

import 'package:flutter/widgets.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:fl_page_lifecycle/fl_page_lifecycle.dart';

/// 读 `FlLifecycleManager.stream` / `lifecycle` 没有副作用：binding 初始化之前
/// （例如写在 `main()` 的 `runApp` 之前）读它不会抛异常。
///
/// 单独成文件且只用 `test()`：同一文件里只要出现 `testWidgets`，声明阶段就会
/// 初始化测试 binding，这条用例就测不到「尚未初始化」的情形了。
void main() {
  test('binding 初始化之前只读 getter 不抛异常', () {
    expect(() => FlLifecycleManager.instance.stream, returnsNormally);
    expect(() => FlLifecycleManager.instance.lifecycle, returnsNormally);
    expect(FlLifecycleManager.instance.stream.isBroadcast, isTrue);
  });

  test('binding 初始化之前订阅：在订阅那一刻报出 binding 未初始化', () {
    Object? error;
    final subscription = runZonedGuardedCapture(
      () => FlLifecycleManager.instance.stream.listen((_) {}),
      (e) => error = e,
    );
    expect(error, isA<FlutterError>());
    expect('$error', contains('Binding has not yet been initialized'));
    unawaited(subscription?.cancel());
  });
}

/// 订阅时的异常可能同步抛出，也可能经由 zone 报告——两种都收进来。
T? runZonedGuardedCapture<T>(T Function() body, void Function(Object) onError) {
  T? result;
  try {
    result = runZonedGuarded(body, (e, _) => onError(e));
  } catch (e) {
    onError(e);
  }
  return result;
}
