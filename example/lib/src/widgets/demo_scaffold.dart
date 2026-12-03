import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import 'demo_theme.dart';
import 'lifecycle_log.dart';

/// 示例页上的一个操作。
///
/// 点下去时 [DemoScaffold] 会先往日志里插一行分段标题（操作名），再执行
/// [onTap]——于是日志读起来就是「点了什么 → 发生了什么」。
class DemoAction {
  const DemoAction({
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;
}

/// 各示例页共用的骨架：说明 → 操作分组 →（可选的额外区域）→ 日志分组。
class DemoScaffold extends StatelessWidget {
  const DemoScaffold({
    super.key,
    required this.title,
    required this.log,
    this.doc,
    this.hint,
    this.actions = const [],
    this.extra,
    this.logTitle,
    this.appBar = true,
    this.bottomNavigationBar,
  });

  final String title;

  /// 本页的使用文档（`assets/docs/` 下的文档名，不带 `.md`），导航栏右侧的
  /// 「文档」按钮打开它。外层已有导航栏（[appBar] 为 false）时由外层负责。
  final String? doc;

  /// 一两句话：这页在演示什么、该看什么。
  final String? hint;

  final List<DemoAction> actions;

  /// 放在操作和日志之间的内容，比如内嵌的 TabBarView。
  final Widget? extra;

  final LifecycleLogController log;

  final String? logTitle;

  /// 外层已经有导航栏（PageView 的子页、嵌套 Navigator 里的页）时置 false，
  /// 标题改为显示在正文顶部。
  final bool appBar;

  final Widget? bottomNavigationBar;

  @override
  Widget build(BuildContext context) {
    final c = DemoColors.of(context);

    return Scaffold(
      appBar: appBar ? DemoAppBar(title: title, doc: doc, log: log) : null,
      bottomNavigationBar: bottomNavigationBar,
      body: SafeArea(
        top: !appBar,
        bottom: bottomNavigationBar == null,
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (!appBar)
                Padding(
                  padding: const EdgeInsets.fromLTRB(4, 16, 4, 0),
                  child: Text(
                    title,
                    style: TextStyle(
                      color: c.label,
                      fontSize: 22,
                      fontWeight: FontWeight.w700,
                      letterSpacing: -0.5,
                    ),
                  ),
                ),
              if (hint != null)
                Padding(
                  padding: const EdgeInsets.fromLTRB(4, 10, 4, 0),
                  child: Text(
                    hint!,
                    style: TextStyle(
                      color: c.secondaryLabel,
                      fontSize: 13,
                      height: 1.4,
                    ),
                  ),
                ),
              if (actions.isNotEmpty) ...[
                const SizedBox(height: 18),
                GroupedSection(
                  header: '操作',
                  separatorIndent: 48,
                  children: [
                    for (final action in actions)
                      GroupedActionRow(
                        icon: action.icon,
                        label: action.label,
                        onTap: () {
                          log.mark(action.label);
                          action.onTap();
                        },
                      ),
                  ],
                ),
              ],
              if (extra != null) ...[const SizedBox(height: 18), extra!],
              const SizedBox(height: 18),
              Expanded(
                child: LifecycleLogPanel(controller: log, title: logTitle),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// 演示用的弹窗与底部弹层，各页共用。
abstract final class DemoOverlays {
  /// iOS 风格的提示框。`CupertinoDialogRoute` 同样是 `PopupRoute`，
  /// 下方页面只 pause 不 stop。
  static void showAlert(BuildContext context, {bool useRootNavigator = true}) {
    showCupertinoDialog<void>(
      context: context,
      useRootNavigator: useRootNavigator,
      builder: (dialogContext) => CupertinoAlertDialog(
        title: const Text('弹窗'),
        content: const Text('弹窗下面的页面仍然可见，所以只 pause，不 stop。'),
        actions: [
          CupertinoDialogAction(
            isDefaultAction: true,
            onPressed: () => Navigator.of(dialogContext).pop(),
            child: const Text('关闭'),
          ),
        ],
      ),
    );
  }

  static void showSheet(BuildContext context) {
    showModalBottomSheet<void>(
      context: context,
      builder: (sheetContext) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              GroupedSection(
                footer: '和弹窗一样，下面的页面只 pause，关闭后 resume。',
                children: [
                  GroupedActionRow(
                    icon: CupertinoIcons.xmark_circle,
                    label: '关闭',
                    onTap: () => Navigator.of(sheetContext).pop(),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
    );
  }
}
