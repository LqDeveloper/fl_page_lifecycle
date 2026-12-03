import 'package:meta/meta.dart';

/// 页面 path 的两条拼接规则。页面的 `pagePath` 与 tracker 事件里的 `path` 都
/// 经这里算，口径一致。全是静态方法，不实例化。
@internal
abstract final class FlPath {
  /// 把一段路由拼到 [base] 后面：`/home` + `/trade` → `/home/trade`。
  ///
  /// 直接拼接，只保证中间恰好一个 `/`：[base] 结尾的 `/` 去掉（根路由 `/` 拼
  /// `/trade` 得到 `/trade`，不会出现 `//`），[segment] 开头没有 `/` 时补上。
  /// 任意一边为 null 或空串时返回另一边；都没有返回 null。[base] 非空而 [segment]
  /// 只是一个 `/` 时返回 [base]。
  static String? join(String? base, String? segment) {
    if (segment == null || segment.isEmpty) {
      return (base == null || base.isEmpty) ? null : base;
    }
    if (base == null || base.isEmpty) {
      return segment;
    }
    if (segment == '/') {
      // 嵌套路由栈的根路由通常就叫 `/`：它就是外层那一页本身，不多拼一段。
      return base;
    }
    final head = base.endsWith('/') ? base.substring(0, base.length - 1) : base;
    return segment.startsWith('/') ? '$head$segment' : '$head/$segment';
  }

  /// 路由名里作为 path 的那一段：去掉 query（`?` 起）与 fragment（`#` 起）。
  ///
  /// path 是页面的标识，query 不属于标识；更重要的是子页的 path 要拼在它后面，
  /// 不去掉的话会得到 `/reset?token=abc/feed`——子页那一段落进了 query，按 URL
  /// 清洗时会被一起丢掉，而 token 却跟着 path 上报。路由名为 null、或去掉之后
  /// 为空时返回 null。事件的 `name` 字段不经过这里，仍是原样的路由名。
  static String? ofRoute(String? name) {
    if (name == null) {
      return null;
    }
    var end = name.length;
    final query = name.indexOf('?');
    if (query >= 0) {
      end = query;
    }
    final fragment = name.indexOf('#');
    if (fragment >= 0 && fragment < end) {
      end = fragment;
    }
    final path = name.substring(0, end);
    return path.isEmpty ? null : path;
  }
}
