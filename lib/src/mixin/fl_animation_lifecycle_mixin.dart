import 'package:flutter/material.dart';

import '../delegate/fl_route_animation_binding.dart';

/// 页面入场/退场动画感知 Mixin — 独立版。
///
/// 只关心路由转场动画，不订阅路由事件、不参与可见性状态机。需要完整页面
/// 生命周期时用 `FlPageLifecycleMixin`（它已内置同一份动画监听），
/// **两者不要叠加使用**。
mixin FlAnimationLifecycleMixin<T extends StatefulWidget> on State<T> {
  /// 动画状态监听，与 `FlPageRouteDelegate` 共用同一份实现。
  late final FlRouteAnimationBinding _animation = FlRouteAnimationBinding(
    onEnterStart: onPageEnterAnimationStart,
    onEnterEnd: onPageEnterAnimationEnd,
    onLeaveStart: onPageLeaveAnimationStart,
    onLeaveEnd: onPageLeaveAnimationEnd,
  );

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    // 「首次成功才绑定、拿不到 ModalRoute 就留到下次重试」的语义由 binding 持有，
    // 见 [FlRouteAnimationBinding.attachOnceFrom]。
    _animation.attachOnceFrom(context);
  }

  @override
  void dispose() {
    _animation.detach();
    super.dispose();
  }

  /// 入场转场动画开始（`AnimationStatus.forward`）。
  ///
  /// **首次 push 入场时不保证触发**（dialog、bottom sheet、没有 `HeroController`
  /// 的嵌套 Navigator 里收不到），不要依赖它做首屏逻辑；需要「页面开始进场」请用
  /// `initState`。与可见性状态机无关，没有幂等保证。
  ///
  /// iOS 侧滑返回**开始拖动**时也会收到本回调（不是 leaveStart）：此刻的意思是
  /// 「用户开始往外拖」，不是页面在入场。
  ///
  /// 触发条件与时序详见 `FlLifecycleState.onPageEnterAnimationStart`。
  @protected
  void onPageEnterAnimationStart() {}

  /// 入场转场动画结束（`AnimationStatus.completed`），适合把重量级操作推迟到这里。
  ///
  /// **可能触发两次**（iOS 侧滑返回拖到一半放弃），放在这里的请求、埋点须自行幂等。
  ///
  /// 详见 `FlLifecycleState.onPageEnterAnimationEnd`。
  @protected
  void onPageEnterAnimationEnd() {}

  /// 退场转场动画开始（`AnimationStatus.reverse`）。
  ///
  /// iOS 侧滑返回在松手、确定返回时才发出（开始拖动时收到的是 enterStart），不可逆操作仍建议放在
  /// [onPageLeaveAnimationEnd] 或 `dispose`。
  ///
  /// 详见 `FlLifecycleState.onPageLeaveAnimationStart`。
  @protected
  void onPageLeaveAnimationStart() {}

  /// 退场转场动画结束（`AnimationStatus.dismissed`），页面确实退出了，适合放
  /// 不可逆操作。
  ///
  /// 详见 `FlLifecycleState.onPageLeaveAnimationEnd`。
  @protected
  void onPageLeaveAnimationEnd() {}
}
