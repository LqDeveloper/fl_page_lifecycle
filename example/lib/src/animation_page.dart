import 'package:flutter/cupertino.dart';
import 'package:fl_page_lifecycle/fl_page_lifecycle.dart';

import 'widgets/demo_scaffold.dart';
import 'widgets/lifecycle_log.dart';

class AnimationPage extends StatefulWidget {
  const AnimationPage({super.key});

  @override
  State<AnimationPage> createState() => _AnimationPageState();
}

class _AnimationPageState extends State<AnimationPage>
    with FlAnimationLifecycleMixin {
  final _log = LifecycleLogController(name: 'AnimationPage');

  @override
  Widget build(BuildContext context) {
    return DemoScaffold(
      doc: 'animation_page',
      title: 'FlAnimationLifecycleMixin',
      hint:
          '只关心转场动画。iOS 上从左边缘开始拖，收到的是 enterStart；拖一半松手弹回，再收到 enterEnd。拖过去真的返回时才发 leaveStart / leaveEnd，那时本页已经在离开，日志看不到，看终端。',
      log: _log,
      actions: [
        DemoAction(
          icon: CupertinoIcons.arrow_left,
          label: '返回',
          onTap: () => Navigator.of(context).pop(),
        ),
      ],
    );
  }

  @override
  void onPageEnterAnimationStart() {
    super.onPageEnterAnimationStart();
    _log.log('onPageEnterAnimationStart');
  }

  @override
  void onPageEnterAnimationEnd() {
    super.onPageEnterAnimationEnd();
    _log.log('onPageEnterAnimationEnd');
  }

  @override
  void onPageLeaveAnimationStart() {
    super.onPageLeaveAnimationStart();
    _log.log('onPageLeaveAnimationStart');
  }

  @override
  void onPageLeaveAnimationEnd() {
    super.onPageLeaveAnimationEnd();
    _log.log('onPageLeaveAnimationEnd');
  }
}
