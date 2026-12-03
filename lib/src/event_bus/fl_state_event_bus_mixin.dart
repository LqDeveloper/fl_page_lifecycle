import 'dart:async';

import 'package:flutter/material.dart';

import '../lifecycle/fl_lifecycle_guard.dart';
import 'fl_global_event_bus.dart';

/// 在 `State` 中收发全局事件的 mixin，订阅由本 mixin 在 `dispose` 中自动取消。
///
/// 解决的是事件总线最常见的泄漏形态：页面订阅了全局流却忘了 cancel，闭包一直
/// 持有 `State`，整棵子树无法 GC。混入后只管 [observeEvent]，释放不用操心。
///
/// ```dart
/// class _FeedPageState extends State<FeedPage> with FlStateEventBusMixin {
///   @override
///   void initState() {
///     super.initState();
///     observeEvent<LoginSuccess>(_handleLogin);   // 传方法引用，不要写闭包
///   }
///
///   void _handleLogin(LoginSuccess event) => setState(() => _refresh());
/// }
/// ```
///
/// 覆写 `dispose` 时必须调 `super.dispose()`（已标注 `@mustCallSuper`），
/// 否则订阅不会被取消。
mixin FlStateEventBusMixin<S extends StatefulWidget> on State<S> {
  final List<StreamSubscription<dynamic>> _subscriptions =
      <StreamSubscription<dynamic>>[];

  /// 已登记的 (事件类型, 回调) 组合，用于挡掉重复订阅，见 [observeEvent]。
  final Set<(Type, Function)> _observed = <(Type, Function)>{};

  /// `dispose` 已经执行过。之后的 [observeEvent] 一律忽略，见那里的说明。
  bool _eventBusDisposed = false;

  Stream<T> _on<T>() {
    return FlGlobalEventBus.observeEvent<T>();
  }

  /// 订阅 [T] 类型的事件，订阅会在 `dispose` 中自动取消。
  ///
  /// **只应在 `initState`（或 `onPageInit`）中调用一次。** 本方法不会解除任何
  /// 已有订阅，写进 `build` / `onPageResume` 这类会重复执行的地方，订阅数就会
  /// 随每次重建、每次回到前台线性增长：同一个事件回调多次，闭包持有的对象
  /// 也跟着堆积，症状通常表现为埋点重复上报或接口重复请求。
  ///
  /// 为此这里挡了一道：同一个 (T, [onData]) 组合重复登记时直接忽略，
  /// 并在 debug 模式下 `assert` 报错。注意**只有传方法引用**
  /// （`observeEvent<Foo>(_handleFoo)`）才拦得住——每次现写的闭包字面量
  /// 彼此不相等，识别不出来，仍然会重复订阅。
  ///
  /// 同一个事件类型配不同的回调是合法的，不受影响。
  ///
  /// **页面销毁之后调用会被忽略**（debug 下 `assert` 报错）。典型场景是在异步
  /// 回调里才订阅、而回来时页面已经关了：这时 `dispose` 早已执行完，新订阅再也
  /// 不会有人取消，全局总线会一直留住这个页面，回调也会继续在已销毁的 `State`
  /// 上执行。
  @protected
  void observeEvent<T>(void Function(T event) onData) {
    if (_eventBusDisposed) {
      assert(
        false,
        'observeEvent<$T> 在 $runtimeType 销毁之后才被调用（常见于异步回调里订阅）。'
        '这条订阅已被忽略——它不会再有人取消，会让全局总线一直留住这个页面。'
        '请在 initState 中订阅，或在异步回调里先判断 mounted。',
      );
      return;
    }
    if (!_observed.add((T, onData))) {
      assert(
        false,
        'observeEvent<$T> 重复订阅了同一个回调。'
        '请把它移到 initState 中只调用一次——写在 build / onPageResume 里会让'
        '订阅数随重建次数线性增长。本次订阅已被忽略。',
      );
      return;
    }
    // 包 guard 的理由与 `FlAppLifecycleDelegate` 相同：这里的调用方是
    // `StreamSubscription`，别的订阅者本来就不受影响，包它是为了让异常与本库
    // 其余回调一样走 [FlutterError.onError]，而不是作为未捕获的异步错误交给
    // zone——后者少了 library 与 context 两层信息，且使用方在 widget 测试里
    // 没法用 `tester.takeException()` 消费掉。
    _subscriptions.add(
      _on<T>().listen((event) => FlLifecycleGuard.run(() => onData(event))),
    );
  }

  /// 向全局总线发布一个事件。
  ///
  /// 按事件的**运行时类型**投递：所有订阅了它的类型或其父类型的订阅者都会收到，
  /// 包括本页自己。泛型参数 [T] 只用于静态检查，不参与路由，见
  /// `FlGlobalEventBus.dispatchEvent`。
  @protected
  void dispatchEvent<T>(T event) {
    FlGlobalEventBus.dispatchEvent<T>(event);
  }

  @override
  @mustCallSuper
  void dispose() {
    _eventBusDisposed = true;
    for (final sub in _subscriptions) {
      unawaited(sub.cancel());
    }
    _subscriptions.clear();
    _observed.clear();
    super.dispose();
  }
}
