import 'package:flutter/material.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:fl_page_lifecycle/fl_page_lifecycle.dart';
import 'package:fl_page_lifecycle/src/lifecycle/lifecycle_route_aware.dart';

/// `FlRouteObserver` 的订阅表以路由为弱引用键：订阅了却没退订、路由也没经过
/// pop / remove 就不再被引用时，订阅者（连同它背后的页面）必须能被回收。
///
/// 正常路径上退订由宿主 `dispose` 完成，这条用例守的是退订**没有执行**的情况——
/// 例如 release 构建里漏写了 `super.dispose()`：框架不再断言、照常卸载，只有
/// 本库的退订被跳过。订阅表若是 `Map`，全局单例会永久留住这些页面。
void main() {
  test('没有退订的订阅者，在路由不再被引用后能被回收', () async {
    final refs = <WeakReference<Object>>[
      for (var i = 0; i < 5; i++) _subscribeAndForget(),
    ];

    await _collectUntil(() => refs.every((r) => r.target == null));

    expect(
      refs.where((r) => r.target != null),
      isEmpty,
      reason: '订阅表不该让全局单例留住已经没人引用的路由与订阅者',
    );
  });
}

WeakReference<Object> _subscribeAndForget() {
  final route = MaterialPageRoute<void>(builder: (_) => const SizedBox());
  final subscriber = _Orphan(route);
  FlRouteObserver.instance.subscribe(route, subscriber);
  return WeakReference<Object>(subscriber);
}

/// 制造分配压力直到 [done] 成立或超出上限。不依赖 VM service，`flutter test`
/// 默认环境下即可工作；分配的大块内存会进老生代，促使完整的标记清除发生。
Future<void> _collectUntil(bool Function() done) async {
  for (var i = 0; i < 200 && !done(); i++) {
    // ignore: unused_local_variable
    final garbage = List<List<int>>.generate(
      8,
      (_) => List<int>.filled(1 << 17, i),
    );
    await Future<void>.delayed(Duration.zero);
  }
}

/// 一个订阅了却永远不会退订的订阅者，并且像真实的路由委托一样反过来引用自己
/// 的路由——弱引用表必须在这种「值引用键」的情况下仍能回收。
class _Orphan implements LifecycleRouteAware {
  _Orphan(this.route);

  final Route<dynamic> route;

  /// 代表页面子树占用的内存。
  final List<int> payload = List<int>.filled(1 << 16, 0);

  @override
  void routePagePause() {}

  @override
  void routePageResume() {}

  @override
  void routePageStart() {}

  @override
  void routePageStop() {}
}
