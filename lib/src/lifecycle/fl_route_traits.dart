import 'package:flutter/widgets.dart';

import 'package:meta/meta.dart';

/// [route] 盖上来之后，它下面的页面是否仍然留在屏幕上。
///
/// 除了 `PopupRoute`（dialog / bottomSheet），还包括**非不透明**的路由
/// （`PageRouteBuilder(opaque: false)`、以非不透明 `PageRoute` 实现的第三方
/// 底部弹层）：框架此时仍在绘制下层页面。
///
/// 生命周期（下层只 pause 不 stop）、事件里的类别（`FlRouteInfo.isPopup`）、
/// 停留时长（下层的停留不中断）三处用的是同一个判据，所以单独放一个文件，
/// 谁都可以 import 它而不必互相依赖。
///
/// 库内部使用，不属于公开 API。
@internal
bool flRouteKeepsBelowVisible(Route<dynamic> route) =>
    route is PopupRoute || (route is TransitionRoute && !route.opaque);
