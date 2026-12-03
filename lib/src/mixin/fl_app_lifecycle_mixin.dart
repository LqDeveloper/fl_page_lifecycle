import 'package:flutter/material.dart';

import '../delegate/fl_app_lifecycle_delegate.dart';
import '../lifecycle/fl_lifecycle_guard.dart';
import '../lifecycle/fl_lifecycle_manager.dart';
import '../lifecycle/fl_lifecycle_state.dart';

/// 只关心 **App 前后台 / [AppLifecycleState]** 的页面 mixin。
///
/// 订阅逻辑本身全部在 [FlAppLifecycleDelegate] 中，本 mixin 只做两件事：
/// 在 `initState` / `dispose` 中自动 attach / detach，并把委托的回调转成
/// 子类可覆写的模板方法。因此**不需要**手动调用任何初始化 / 释放方法。
///
/// App 相关的回调与 `FlPageLifecycleMixin`（打开 `observeAppLifecycle` 时）
/// 同名、同时机：过滤后的 [onAppForeground] / [onAppBackground]，原始状态的
/// [onAppResume] / [onAppInactive] / [onAppPause]，以及收到全部原始状态的
/// [appLifecycleChanged]。两者之间换用不用改回调。
///
/// 需要完整页面生命周期（start / resume / pause / stop 等）时用
/// `FlPageLifecycleMixin`，它已经内置了同一个委托，不要与本 mixin 叠加使用。
///
/// ```dart
/// class _VideoPageState extends State<VideoPage> with FlAppLifecycleMixin {
///   @override
///   void onAppBackground() => _player.pause();
///
///   @override
///   void onAppForeground() => _player.play();
/// }
/// ```
mixin FlAppLifecycleMixin<T extends StatefulWidget> on State<T> {
  /// App 生命周期相关处理（前后台切换、AppLifecycleState）全部委托给它。
  late final FlAppLifecycleDelegate _appDelegate = FlAppLifecycleDelegate(
    onForeground: onAppForeground,
    onBackground: onAppBackground,
    onStateChanged: _handleStateChanged,
  );

  /// App 当前是否位于前台。任何时机都可读。
  bool get isForeground => _appDelegate.isForeground;

  @override
  void initState() {
    super.initState();
    _appDelegate.attach();
  }

  @override
  void dispose() {
    _appDelegate.detach();
    super.dispose();
  }

  /// 先发细分的原始状态回调，再发 [appLifecycleChanged]，顺序与
  /// `FlPageLifecycleMixin` 里「覆写先调 super」时一致。
  ///
  /// 两者各自 guard：覆写 [appLifecycleChanged] 时不必调 `super`，
  /// 也不会因为它抛异常而丢掉细分回调，反之亦然。
  void _handleStateChanged(AppLifecycleState state) {
    final callback = FlAppLifecycleDelegate.select<VoidCallback>(
      state,
      resumed: onAppResume,
      inactive: onAppInactive,
      paused: onAppPause,
    );
    if (callback != null) {
      FlLifecycleGuard.run(callback);
    }
    FlLifecycleGuard.run(() => appLifecycleChanged(state));
  }

  /// App 切换到前台——**过滤后**的事件，详见 [FlLifecycleState.onAppForeground]。
  ///
  /// 只有完整经历过 `paused` 再回来才发出（由 [FlLifecycleManager] 判定），
  /// `inactive → resumed` 这类短暂中断会被过滤掉。
  @protected
  void onAppForeground() {}

  /// App 进入后台——过滤后的事件，详见 [FlLifecycleState.onAppBackground]。
  @protected
  void onAppBackground() {}

  /// App 进入 `AppLifecycleState.resumed`——**原始状态，不做过滤**：下拉通知栏后
  /// 收起、来电挂断这类没有真正离开 App 的中断也会触发。只要「真的从后台回来」
  /// 请用 [onAppForeground]。
  ///
  /// 详见 `FlLifecycleState.onAppResume`。
  @protected
  void onAppResume() {}

  /// App 进入 `AppLifecycleState.inactive`（可见但不可响应输入的临时中断），
  /// 收到时还判断不了接下来是回前台还是进后台。
  ///
  /// 详见 `FlLifecycleState.onAppInactive`。
  @protected
  void onAppInactive() {}

  /// App 进入 `AppLifecycleState.paused`（已不可见）。
  ///
  /// 详见 `FlLifecycleState.onAppPause`。
  @protected
  void onAppPause() {}

  /// 原始的 [AppLifecycleState] 变化，包括不发细分回调的 `hidden` / `detached`。
  ///
  /// 在细分回调（[onAppResume] / [onAppInactive] / [onAppPause]）之后调用。
  /// 覆写时不需要调 `super`。
  @protected
  void appLifecycleChanged(AppLifecycleState state) {}
}
