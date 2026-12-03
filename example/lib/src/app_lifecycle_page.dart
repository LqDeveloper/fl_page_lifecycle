import 'package:flutter/cupertino.dart';
import 'package:fl_page_lifecycle/fl_page_lifecycle.dart';

import 'widgets/demo_scaffold.dart';
import 'widgets/lifecycle_log.dart';

class AppLifecyclePage extends StatefulWidget {
  const AppLifecyclePage({super.key});

  @override
  State<AppLifecyclePage> createState() => _AppLifecyclePageState();
}

/// 只混入 `FlAppLifecycleMixin`：本页只关心 App 前后台，不需要页面可见性那一套。
class _AppLifecyclePageState extends State<AppLifecyclePage>
    with FlAppLifecycleMixin {
  final _log = LifecycleLogController(name: 'AppLifecyclePage');

  @override
  Widget build(BuildContext context) {
    return DemoScaffold(
      doc: 'app_lifecycle_page',
      title: 'FlAppLifecycleMixin',
      hint: '把 App 切到后台再切回来。下拉通知栏这类短暂中断只有 inactive，没有 foreground / background。',
      log: _log,
      actions: [
        DemoAction(
          icon: CupertinoIcons.info,
          label: '读取 isForeground',
          onTap: () => _log.log('isForeground $isForeground'),
        ),
      ],
    );
  }

  @override
  void onAppForeground() {
    super.onAppForeground();
    _log.log('onAppForeground');
  }

  @override
  void onAppBackground() {
    super.onAppBackground();
    _log.log('onAppBackground');
  }

  @override
  void appLifecycleChanged(AppLifecycleState state) {
    super.appLifecycleChanged(state);
    _log.log('state ${state.name}', detail: 'appLifecycleChanged');
  }
}
