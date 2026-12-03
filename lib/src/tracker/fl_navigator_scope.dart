import 'package:flutter/widgets.dart';
import 'package:meta/meta.dart';

import '../widget/fl_page_index_scope.dart';

/// 一个 `Navigator` 外面最近一层 `FlPageIndexScope`：可见性（停留计时用）与它的
/// path（嵌套路由栈里的路由拼 `path` 用）。
@internal
typedef FlScopeBinding = ({
  Listenable listenable,
  bool Function() isVisible,
  String? path,
});

/// 见 [FlNavigatorScopes.scopeLookup]。
@internal
typedef FlScopeLookup = FlScopeBinding? Function(BuildContext context);

/// `Navigator` → 它外面那一层容器子页（tab 内独立路由栈）。
///
/// 停留计时要知道外层那一页是不是当前页，路由的 `path` 要拼上外层那一页的
/// path（`/home/feed` + `/detail`）；两者共用这里按 `Navigator` 记下的同一份
/// 结果。按 [Expando] 挂在 `NavigatorState` 上，`Navigator` 被回收时跟着消失。
@internal
final class FlNavigatorScopes {
  FlNavigatorScopes._();

  /// 全局唯一实例。
  static final FlNavigatorScopes instance = FlNavigatorScopes._();

  /// 从一个 `BuildContext` 往上找最近一层 `FlPageIndexScope`。库里**唯一**的
  /// 这类查找；可替换只是为了测试能模拟查找失败。
  FlScopeLookup scopeLookup = _lookupScope;

  /// **不建立依赖**——`Navigator` 不该因为本库在看它的环境而多出任何重建。
  static FlScopeBinding? _lookupScope(BuildContext context) {
    final data = context.getInheritedWidgetOfExactType<FlPageIndexScopeData>();
    if (data == null) {
      return null;
    }
    final visibility = data.visibility;
    return (
      listenable: visibility,
      isVisible: () => visibility.value.visible,
      path: data.path,
    );
  }

  final Expando<_Resolved> _resolved = Expando<_Resolved>('fl_navigator_scope');

  /// 现查 [navigator] 外面那一层 Scope 并记下，返回查到的结果（不在任何 Scope
  /// 里时为 null）。查找抛出的异常原样交给调用方。
  ///
  /// 只能在 [navigator] 活跃时调用：往上查祖先必须在元素树稳定时做。路由钩子
  /// 每次回调都调一次（此刻 `Navigator` 一定活跃），停留计时器首次见到一个
  /// `Navigator` 时也调一次；[outerPathOf] 只读这里记下的值，因此停留事件在树
  /// 拆除途中构造也不会去碰已经停用的元素。
  FlScopeBinding? resolve(NavigatorState navigator) {
    if (!navigator.mounted) {
      return null;
    }
    final binding = scopeLookup(navigator.context);
    _resolved[navigator] = _Resolved(binding);
    return binding;
  }

  /// [route] 所在 `Navigator` 外面那一层 Scope 的 path；不在任何 Scope 里、
  /// 或还没解析过时为 null。
  String? outerPathOf(Route<dynamic> route) {
    final navigator = route.navigator;
    final binding = navigator == null ? null : _resolved[navigator]?.binding;
    return binding?.path;
  }
}

/// [Expando] 存不了 null，「查过、外面没有 Scope」要用一个壳装起来。
final class _Resolved {
  _Resolved(this.binding);

  final FlScopeBinding? binding;
}
