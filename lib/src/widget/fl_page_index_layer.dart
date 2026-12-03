part of 'fl_page_index_scope.dart';

/// 一层 `PageView` / `TabBarView` 共享的换页状态，按控制器区分。
///
/// 这一层的每一页各有各的 [FlPageIndexScope]，但「当前停在第几页」是**层**的
/// 属性而不是页的属性。放在页上会有个绕不过去的洞：翻页途中才挂载的页没有旧
/// 页码可言，于是 `onPageIndexChanged` 的 `from` 恒为 -1 被整条挡掉——而那通常
/// 正是**刚切过去的那一页**，最该收到事件的一页反而收不到。
///
/// 收到这里之后，一次翻页里所有页读到的是同一对 (previousIndex, currentIndex)。
///
/// 用 [Expando] 而不是 `Map`：控制器被回收时本条目跟着消失，不需要任何注销，
/// 也不会让一个早已销毁的 `PageView` 的控制器留在全局表里。
final Expando<_FlPageIndexLayer> _layers = Expando<_FlPageIndexLayer>(
  'fl_page_index_layer',
);

_FlPageIndexLayer _layerOf(Listenable controller) =>
    _layers[controller] ??= _FlPageIndexLayer();

/// 只承载「已经提交出去的页码」这一件事。
///
/// 采样（订阅控制器、读 `indexOf`）**有意留在每个 Scope 上**，没有收到这里来：
/// 收敛掉的重复劳动只有每帧 N 次几个浮点运算，量级是微秒，而把实时采样值也做成
/// 层级共享会引入一个很难看出来的失效模式——整层的 Scope 全部销毁又重建时
/// （控制器被外部持有、`PageView` 被条件渲染掉再建回来），共享值会跨过那段空窗，
/// 让重建出来的页沿用早已过时的页码。收益微乎其微，不值得换这个风险。
class _FlPageIndexLayer {
  int index = -1;
  int previousIndex = -1;
  int generation = 0;

  /// 提交一个新页码，返回本次是否**真的换了页**——同一次翻页里本层的多个 Scope
  /// 都会调到这里，页码没变的那些是空操作（返回 false），因此它们读到的是同一对
  /// 下标与同一个 generation，而返回 true 的每次换页恰好只有一个。
  bool commit(int newIndex) {
    if (index == newIndex) {
      return false;
    }
    previousIndex = index;
    index = newIndex;
    generation++;
    return true;
  }
}
