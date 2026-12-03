import 'package:flutter/gestures.dart';
import 'package:flutter/widgets.dart';
import 'package:meta/meta.dart';

/// 「这次导航是从哪个子页发起的」——**只有这一个文件**在做这个判断。
///
/// 路由切换事件的两端要补上子页：home 页第三个 tab 的 path 是 `/trade`，点这个
/// tab 里的按钮 push 出去，`from` 是 `/home/trade`；点 home 页自己（tab 外面）
/// 的按钮，`from` 仍是 `/home`。
///
/// 规则只有三条：
///
/// 1. **按下落在哪，就是从哪发起的。** `NavigatorObserver` 拿不到发起导航的
///    `BuildContext`，而导航几乎总是由一次点击触发。按下落在某个子页里时，
///    那个子页调 [tapped] 报上来；
/// 2. **那一页不在显示了，或下一次按下落在别处，这条记录就作废。** 横滑切
///    tab 的那一下落在旧页里，滑完旧页就不算了；点页面自己的按钮、点别的
///    页面，也不再算从那个子页发起（见 [_handlePointer]）；
/// 3. **回来时和离开时一致。** 路由被盖住时用的子页记在它身上（[leaving]），
///    上面的路由 pop / remove 后它露出来时原样取回（[returning]）——返回是点
///    上层页面的返回键触发的，不能再按「按下落在哪」算。
///
/// 没有点击的导航（进 tab 自动弹的窗、定时器、深链、推送）按最近那次按下算：
/// 那个子页还在显示就算它，否则只有路由自己的 path。
///
/// 全部状态是一个整数加两张按 `Route` 弱引用的表。按下记录里的可见性判断会
/// 捕获子页，只活到同一路由上的下一次按下，路由回收时跟着消失。
@internal
final class FlNavigationSource {
  FlNavigationSource._();

  /// 全局唯一实例。
  static final FlNavigationSource instance = FlNavigationSource._();

  /// 最近一次按下的 pointer id——仅当它落在了某个子页里；落在别处时为 null。
  int? _pointer;

  /// [_pointer] 那次按下落在各个路由的哪些子页上：路由 → 子页，从里到外。
  ///
  /// 按路由分开记，是因为一次按下可能同时落在几层路由里（tab 里套着独立的
  /// 路由栈：外层路由的 tab 子页、内层路由的页面都包着这个点），而导航可能发在
  /// 任意一层的 `Navigator` 上。同一路由里嵌套的几层都留着：里层被滑走、外层
  /// 还在时退到外层。每来一次新的按下就换一张新表。
  Expando<List<_Tap>> _taps = Expando<List<_Tap>>('fl_navigation_tapped');

  /// 每个路由上次离开（被盖住、被 pop、被换掉）时用的子页，见 [leaving]。
  final Expando<String> _left = Expando<String>('fl_navigation_left');

  bool _listening = false;

  /// 一次按下（[pointer] 是 `PointerDownEvent.pointer`）落在了 [route] 里
  /// path 为 [path] 的子页上；[isVisible] 回答那一页此刻还在不在显示。
  ///
  /// 嵌套的子页会从里到外依次报上来（命中测试的顺序），按这个顺序记下。
  void tapped(
    int pointer,
    Route<dynamic> route,
    String path,
    bool Function() isVisible,
  ) {
    if (!_listening) {
      _listening = true;
      GestureBinding.instance.pointerRouter.addGlobalRoute(_handlePointer);
    }
    if (pointer != _pointer) {
      _pointer = pointer;
      _taps = Expando<List<_Tap>>('fl_navigation_tapped');
    }
    (_taps[route] ??= <_Tap>[]).add((path: path, isVisible: isVisible));
  }

  /// 每一次按下都会经过这里，并且排在子页自己的 [tapped] **之后**（全局路由
  /// 是事件分发的最后一站）：不是刚记下的那一次，说明这次按在了子页外面。
  void _handlePointer(PointerEvent event) {
    if (event is PointerDownEvent && event.pointer != _pointer) {
      _pointer = null;
    }
  }

  /// [route] 要离开了（被盖住、被 pop、被换掉）：这次导航是从它里面哪个子页
  /// 发起的，返回那个子页的 path——最近一次按下落在其中、**此刻仍在显示**的
  /// 最里面一层；不是从子页发起的返回 null。结果记在 [route] 上，供
  /// [returning] 取回。
  String? leaving(Route<dynamic> route) {
    String? path;
    if (_pointer != null) {
      for (final tap in _taps[route] ?? const <_Tap>[]) {
        if (tap.isVisible()) {
          path = tap.path;
          break;
        }
      }
    }
    _left[route] = path;
    return path;
  }

  /// [route] 重新露出来了：它上次 [leaving] 时记下的子页 path，没有为 null。
  String? returning(Route<dynamic> route) => _left[route];
}

/// 一次按下落在的一个子页：它的 path，以及它此刻还在不在显示。
typedef _Tap = ({String path, bool Function() isVisible});
