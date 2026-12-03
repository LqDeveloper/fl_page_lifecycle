import 'package:flutter/widgets.dart';
import 'package:meta/meta.dart';

import 'fl_page_event.dart';

/// 切换事件的出口：要不要发、往哪发、路由怎么描述。
///
/// 由 `FlPageTracker` 在构造时交给两个钩子实现（`FlRouteTracking`、
/// `FlIndexPageTracking`）。它们只认这几个函数，**不 import
/// `fl_page_tracker.dart`**——依赖只有「出口 → 实现」一个方向，与停留计时器的
/// `FlStayOutlet` 同一个做法。
@internal
typedef FlChangeOutlet = ({
  bool Function() wantsChangeEvents,
  void Function(FlTrackEvent event) emit,
  void Function(
    Route<dynamic> route,
    FlTrackEvent Function(Object? result) build,
  )
  emitWithResult,
  FlRouteInfo Function(Route<dynamic> route, {String? page}) describeRoute,
});
