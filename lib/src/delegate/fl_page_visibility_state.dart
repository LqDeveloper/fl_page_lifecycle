import 'package:flutter/foundation.dart';

/// 页面可见性状态机——`FlPageLifecycleMixin` 与 `FlPageRouteMixin` 共用的
/// start / resume / pause / stop 配对逻辑。
///
/// 两个 mixin 曾各写一份，同一个缺陷要在两处各修一遍（弹窗被 replace 后不补发
/// resume、start 回调里同步改路由栈后多发 resume 都是如此）。现在规则只在这里
/// 写一次，mixin 只负责决定**什么时候**调用，以及事件发给谁。
///
/// 规则：
///
/// - [start] 幂等。已 appeared 时再收到 start 只补 [resume]——那是弹窗被
///   replace / remove 掉、下方页面没拿到配对 resume 的情形；
/// - start 回调之后重新看一眼状态再发 resume：宿主可能在回调里同步 push 了
///   页面（本页已被 [stop]），或同步弹了窗（[_isCovered] 为 true，resume 留给
///   弹窗关闭时补发）；
/// - [stop] 幂等，且先补 [pause] 再发 stop。标志位先翻转再回调，回调里再次
///   触发时能被挡住。
///
/// 还管着宿主 `State` 离开树的那几步，两个 mixin 原本各写一份、靠注释「请保持
/// 同一个形状」对齐：
///
/// - [deactivate] / [activate] / [markDisposed]：从树上摘下期间（含销毁之后）
///   [start] 一律忽略，见 [isDetached]；
/// - [runDetached]：在摘下 / 销毁时同步分发宿主回调，期间 [isDispatchingDetached]
///   为 true，宿主的 `setState` 覆写据此只执行闭包、不标脏。
///
/// 不持有任何订阅，也不做异常隔离——回调怎么发、要不要包 guard 由宿主决定。
@internal
class FlPageVisibilityState {
  FlPageVisibilityState({
    required VoidCallback onStart,
    required VoidCallback onResume,
    required VoidCallback onPause,
    required VoidCallback onStop,
    required bool Function() isCovered,
    VoidCallback? beforeStart,
    bool guardResume = true,
  }) : _onStart = onStart,
       _onResume = onResume,
       _onPause = onPause,
       _onStop = onStop,
       _isCovered = isCovered,
       _beforeStart = beforeStart,
       _guardResume = guardResume;

  final VoidCallback _onStart;
  final VoidCallback _onResume;
  final VoidCallback _onPause;
  final VoidCallback _onStop;

  /// 本页当前是否被别的路由盖着（已挂到路由上且不是栈顶）。
  final bool Function() _isCovered;

  /// 真正发出 start 之前调用一次，`FlPageLifecycleMixin` 用它保证
  /// `onPagePostFrame` 一定早于 start。
  final VoidCallback? _beforeStart;

  /// resume / pause 是否幂等。
  ///
  /// `FlPageLifecycleMixin` 为 true。`FlPageRouteMixin` 为 false：它的
  /// resume / pause 无条件转发（见该 mixin 的类文档）。
  final bool _guardResume;

  bool _appeared = false;
  bool _resumed = false;
  bool _deactivated = false;
  bool _disposed = false;
  bool _dispatchingDetached = false;

  /// 已发出 start 且尚未发出 stop。
  bool get isAppeared => _appeared;

  /// 已发出 resume 且尚未发出 pause。
  bool get isResumed => _resumed;

  /// 本页是否被别的路由盖着，见构造参数 `isCovered`。
  bool get isCovered => _isCovered();

  /// 宿主已经 `dispose`，见 [markDisposed]。
  bool get isDisposed => _disposed;

  /// 宿主已从树上摘下（[deactivate] 之后、[activate] 之前）或已销毁。
  ///
  /// 期间 [start] 一律忽略：同一帧里晚到的路由事件或帧末回调若把它重新标成
  /// 可见，配对的 stop 就只能等 `dispose` 兜底，而那正是 [deactivate] 要避开的
  /// 时机。
  bool get isDetached => _deactivated || _disposed;

  /// 是否正在 [runDetached] 里同步分发宿主回调。
  bool get isDispatchingDetached => _dispatchingDetached;

  /// 在宿主离开树的过程中执行 [body]，期间 [isDispatchingDetached] 为 true。
  ///
  /// 宿主据此覆写 `setState`：这段时间里 Flutter 不允许 `setState`
  /// （`deactivate` 里断言「called during build」，`dispose` 里断言 Element 已
  /// defunct），而宿主并不知道自己的 pause / stop 这一次是在摘下时被调用的。
  /// 不吞异常，[body] 抛出时照常上抛。
  void runDetached(VoidCallback body) {
    final previous = _dispatchingDetached;
    _dispatchingDetached = true;
    try {
      body();
    } finally {
      _dispatchingDetached = previous;
    }
  }

  /// 宿主 `State.deactivate`：标记为已摘下，并补发与 start 配对的 pause / stop。
  void deactivate() {
    _deactivated = true;
    runDetached(stop);
  }

  /// 宿主 `State.activate`（被 `GlobalKey` 重新挂回树上）：解除 [deactivate] 的
  /// 标记。要不要重新 start 由宿主按当前路由与页码判断。
  void activate() {
    _deactivated = false;
  }

  /// 宿主 `State.dispose` 开头调用：此后 [start] 一律忽略，[isDisposed] 为 true。
  /// 兜底的 stop 由宿主放进 [runDetached] 里自己调。
  void markDisposed() {
    _disposed = true;
  }

  /// 页面变为可见。宿主已摘下或已销毁时忽略，见 [isDetached]。
  void start() {
    if (isDetached) {
      return;
    }
    if (_appeared) {
      resume(); // 弹窗被 replace 后的 resume 补发
      return;
    }
    _beforeStart?.call();
    _appeared = true;
    _onStart();
    if (!_appeared) {
      return; // start 回调里同步 push 了页面，本页已被 stop
    }
    if (_isCovered()) {
      return; // start 回调里同步弹了窗，resume 留给弹窗关闭时补发
    }
    resume();
  }

  /// 页面变为可交互。
  void resume() {
    if (_guardResume && _resumed) {
      return;
    }
    _resumed = true;
    _onResume();
  }

  /// 页面失去交互焦点。
  void pause() {
    if (_guardResume && !_resumed) {
      return;
    }
    _resumed = false;
    _onPause();
  }

  /// 页面完全不可见。
  void stop() {
    if (!_appeared) {
      return;
    }
    _appeared = false;
    pause();
    _onStop();
  }
}
