import 'package:flutter/material.dart';

import 'lifecycle_log.dart';
import 'usage_doc_sheet.dart';

/// iOS 系统配色（与 UIKit 的 system colors 对齐），亮暗各一套。
class DemoColors {
  const DemoColors._({
    required this.background,
    required this.cell,
    required this.bar,
    required this.separator,
    required this.label,
    required this.secondaryLabel,
    required this.tertiaryLabel,
    required this.tint,
    required this.segmentFill,
    required this.segmentThumb,
    required this.green,
    required this.orange,
    required this.purple,
    required this.red,
    required this.teal,
    required this.indigo,
    required this.pink,
    required this.gray,
  });

  /// 分组列表的底色。
  final Color background;

  /// 分组里每一行的底色。
  final Color cell;

  /// 导航栏、标签栏。
  final Color bar;
  final Color separator;
  final Color label;
  final Color secondaryLabel;
  final Color tertiaryLabel;

  /// 系统蓝，按钮与链接的颜色。
  final Color tint;
  final Color segmentFill;
  final Color segmentThumb;

  final Color green;
  final Color orange;
  final Color purple;
  final Color red;
  final Color teal;
  final Color indigo;
  final Color pink;
  final Color gray;

  static const light = DemoColors._(
    background: Color(0xFFF2F2F7),
    cell: Color(0xFFFFFFFF),
    bar: Color(0xFFF9F9F9),
    separator: Color(0xFFD1D1D6),
    label: Color(0xFF000000),
    secondaryLabel: Color(0xFF8A8A8E),
    tertiaryLabel: Color(0xFFC4C4C7),
    tint: Color(0xFF007AFF),
    segmentFill: Color(0xFFE3E3E8),
    segmentThumb: Color(0xFFFFFFFF),
    green: Color(0xFF34C759),
    orange: Color(0xFFFF9500),
    purple: Color(0xFFAF52DE),
    red: Color(0xFFFF3B30),
    teal: Color(0xFF30B0C7),
    indigo: Color(0xFF5856D6),
    pink: Color(0xFFFF2D55),
    gray: Color(0xFF8E8E93),
  );

  static const dark = DemoColors._(
    background: Color(0xFF000000),
    cell: Color(0xFF1C1C1E),
    bar: Color(0xFF161618),
    separator: Color(0xFF38383A),
    label: Color(0xFFFFFFFF),
    secondaryLabel: Color(0xFF8D8D93),
    tertiaryLabel: Color(0xFF5A5A5F),
    tint: Color(0xFF0A84FF),
    segmentFill: Color(0xFF2C2C2E),
    segmentThumb: Color(0xFF636366),
    green: Color(0xFF30D158),
    orange: Color(0xFFFF9F0A),
    purple: Color(0xFFBF5AF2),
    red: Color(0xFFFF453A),
    teal: Color(0xFF40C8E0),
    indigo: Color(0xFF5E5CE6),
    pink: Color(0xFFFF375F),
    gray: Color(0xFF8E8E93),
  );

  static DemoColors of(BuildContext context) =>
      Theme.of(context).brightness == Brightness.dark ? dark : light;
}

/// 示例 App 的主题：iOS 原生风格的分组列表。
abstract final class DemoTheme {
  /// 代码与时间用的等宽字体：iOS 是 Menlo，Android 是 monospace。
  static const String mono = 'Menlo';
  static const List<String> monoFallback = ['monospace', 'Courier New'];

  static ThemeData light() => _build(Brightness.light, DemoColors.light);

  static ThemeData dark() => _build(Brightness.dark, DemoColors.dark);

  static ThemeData _build(Brightness brightness, DemoColors c) {
    final scheme =
        ColorScheme.fromSeed(
          seedColor: c.tint,
          brightness: brightness,
        ).copyWith(
          primary: c.tint,
          onPrimary: Colors.white,
          surface: c.background,
          onSurface: c.label,
          onSurfaceVariant: c.secondaryLabel,
          outline: c.tertiaryLabel,
          outlineVariant: c.separator,
          surfaceContainerLowest: c.cell,
          surfaceContainerLow: c.cell,
          surfaceContainer: c.cell,
          surfaceContainerHigh: c.cell,
          surfaceContainerHighest: c.segmentFill,
        );
    final base = ThemeData(
      colorScheme: scheme,
      useMaterial3: true,
      // iOS 没有水波纹，按下只有一层浅灰高亮。
      splashFactory: NoSplash.splashFactory,
      highlightColor: c.separator.withValues(alpha: 0.45),
    );
    final text = base.textTheme.apply(
      bodyColor: c.label,
      displayColor: c.label,
    );

    return base.copyWith(
      textTheme: text,
      scaffoldBackgroundColor: c.background,
      appBarTheme: AppBarTheme(
        backgroundColor: c.bar,
        foregroundColor: c.tint,
        surfaceTintColor: Colors.transparent,
        centerTitle: true,
        elevation: 0,
        scrolledUnderElevation: 0,
        toolbarHeight: 48,
        iconTheme: IconThemeData(color: c.tint),
        actionsIconTheme: IconThemeData(color: c.tint),
        titleTextStyle: TextStyle(
          color: c.label,
          fontSize: 17,
          fontWeight: FontWeight.w600,
          letterSpacing: -0.4,
        ),
      ),
      cardTheme: CardThemeData(
        elevation: 0,
        margin: EdgeInsets.zero,
        color: c.cell,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
        clipBehavior: Clip.antiAlias,
      ),
      dividerTheme: DividerThemeData(
        color: c.separator,
        thickness: 0.5,
        space: 0.5,
      ),
      textButtonTheme: TextButtonThemeData(
        style: TextButton.styleFrom(
          foregroundColor: c.tint,
          textStyle: const TextStyle(fontSize: 17, letterSpacing: -0.4),
          splashFactory: NoSplash.splashFactory,
        ),
      ),
      navigationBarTheme: NavigationBarThemeData(
        height: 52,
        elevation: 0,
        backgroundColor: c.bar,
        surfaceTintColor: Colors.transparent,
        indicatorColor: Colors.transparent,
        overlayColor: const WidgetStatePropertyAll(Colors.transparent),
        iconTheme: WidgetStateProperty.resolveWith(
          (states) => IconThemeData(
            size: 25,
            color: states.contains(WidgetState.selected) ? c.tint : c.gray,
          ),
        ),
        labelTextStyle: WidgetStateProperty.resolveWith(
          (states) => TextStyle(
            fontSize: 10,
            fontWeight: FontWeight.w500,
            color: states.contains(WidgetState.selected) ? c.tint : c.gray,
          ),
        ),
      ),
      bottomSheetTheme: BottomSheetThemeData(
        backgroundColor: c.background,
        surfaceTintColor: Colors.transparent,
        dragHandleColor: c.tertiaryLabel,
        showDragHandle: true,
        shape: const RoundedRectangleBorder(
          borderRadius: BorderRadius.vertical(top: Radius.circular(12)),
        ),
      ),
    );
  }
}

/// 0.5 像素的分隔线。
class Hairline extends StatelessWidget {
  const Hairline({super.key});

  @override
  Widget build(BuildContext context) =>
      Container(height: 0.5, color: DemoColors.of(context).separator);
}

/// iOS 风格的导航栏：标题居中，底部一条细线。
///
/// 给了 [doc] 时右侧多一个「文档」按钮，打开本页的使用文档；同时给了 [log]
/// 的话会先在日志里记一笔，免得随后的 pause 看起来来路不明。
class DemoAppBar extends StatelessWidget implements PreferredSizeWidget {
  const DemoAppBar({super.key, required this.title, this.doc, this.log});

  final String title;

  /// `assets/docs/` 下的文档名（不带 `.md`），如 `page_view_page`。
  final String? doc;

  final LifecycleLogController? log;

  @override
  Size get preferredSize => const Size.fromHeight(48.5);

  @override
  Widget build(BuildContext context) {
    final name = doc;
    return AppBar(
      title: Text(title, overflow: TextOverflow.ellipsis),
      actions: [
        if (name != null)
          TextButton(
            onPressed: () {
              log?.mark('查看文档');
              UsageDocSheet.show(context, name);
            },
            child: const Text('文档'),
          ),
        const SizedBox(width: 4),
      ],
      bottom: const PreferredSize(
        preferredSize: Size.fromHeight(0.5),
        child: Hairline(),
      ),
    );
  }
}

/// iOS 风格的标签栏：顶部细线，选中项变蓝，没有指示器。
class DemoNavigationBar extends StatelessWidget {
  const DemoNavigationBar({
    super.key,
    required this.selectedIndex,
    required this.onDestinationSelected,
    required this.destinations,
  });

  final int selectedIndex;
  final ValueChanged<int> onDestinationSelected;
  final List<Widget> destinations;

  @override
  Widget build(BuildContext context) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        const Hairline(),
        NavigationBar(
          selectedIndex: selectedIndex,
          onDestinationSelected: onDestinationSelected,
          labelBehavior: NavigationDestinationLabelBehavior.alwaysShow,
          destinations: destinations,
        ),
      ],
    );
  }
}

/// 外观是 iOS 分段控件的 `TabBar`：仍然由 [TabController] 驱动，
/// 所以能和 `TabBarView` / `FlPageIndexScope` 配合。
class DemoSegmentedTabBar extends StatelessWidget {
  const DemoSegmentedTabBar({
    super.key,
    required this.controller,
    required this.tabs,
  });

  final TabController controller;
  final List<String> tabs;

  @override
  Widget build(BuildContext context) {
    final c = DemoColors.of(context);
    return Container(
      height: 32,
      padding: const EdgeInsets.all(2),
      decoration: BoxDecoration(
        color: c.segmentFill,
        borderRadius: BorderRadius.circular(9),
      ),
      child: TabBar(
        controller: controller,
        tabs: [for (final tab in tabs) Tab(text: tab, height: 28)],
        indicator: BoxDecoration(
          color: c.segmentThumb,
          borderRadius: BorderRadius.circular(7),
          boxShadow: const [
            BoxShadow(
              color: Color(0x1F000000),
              blurRadius: 4,
              offset: Offset(0, 1),
            ),
          ],
        ),
        indicatorSize: TabBarIndicatorSize.tab,
        dividerHeight: 0,
        labelPadding: EdgeInsets.zero,
        labelColor: c.label,
        unselectedLabelColor: c.label,
        labelStyle: const TextStyle(fontSize: 13, fontWeight: FontWeight.w600),
        unselectedLabelStyle: const TextStyle(fontSize: 13),
        overlayColor: const WidgetStatePropertyAll(Colors.transparent),
        splashFactory: NoSplash.splashFactory,
      ),
    );
  }
}

/// iOS 的 inset grouped 分组：灰色小标题 + 白色圆角块 + 行间细线。
class GroupedSection extends StatelessWidget {
  const GroupedSection({
    super.key,
    this.header,
    this.trailing,
    this.footer,
    required this.children,
    this.separatorIndent = 16,
  });

  final String? header;

  /// 标题行右侧的内容，比如「清空」。
  final Widget? trailing;

  final String? footer;
  final List<Widget> children;

  /// 行间细线左侧缩进，与行内文字对齐。
  final double separatorIndent;

  @override
  Widget build(BuildContext context) {
    final c = DemoColors.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (header != null || trailing != null)
          GroupedHeader(text: header ?? '', trailing: trailing),
        ClipRRect(
          borderRadius: BorderRadius.circular(10),
          child: ColoredBox(
            color: c.cell,
            child: Column(
              children: [
                for (var i = 0; i < children.length; i++) ...[
                  if (i > 0)
                    Padding(
                      padding: EdgeInsets.only(left: separatorIndent),
                      child: const Hairline(),
                    ),
                  children[i],
                ],
              ],
            ),
          ),
        ),
        if (footer != null)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 6, 16, 0),
            child: Text(
              footer!,
              style: TextStyle(
                color: c.secondaryLabel,
                fontSize: 13,
                height: 1.35,
              ),
            ),
          ),
      ],
    );
  }
}

/// 分组上方的灰色小标题。
class GroupedHeader extends StatelessWidget {
  const GroupedHeader({super.key, required this.text, this.trailing});

  final String text;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final c = DemoColors.of(context);
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 0, 8, 6),
      child: SizedBox(
        height: 20,
        child: Row(
          children: [
            Expanded(
              child: Text(
                text,
                style: TextStyle(color: c.secondaryLabel, fontSize: 13),
              ),
            ),
            ?trailing,
          ],
        ),
      ),
    );
  }
}

/// 分组里的一行操作：蓝色图标 + 蓝色文字，按下变灰。
class GroupedActionRow extends StatelessWidget {
  const GroupedActionRow({
    super.key,
    required this.icon,
    required this.label,
    required this.onTap,
  });

  final IconData icon;
  final String label;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final c = DemoColors.of(context);
    return InkWell(
      onTap: onTap,
      child: SizedBox(
        height: 42,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16),
          child: Row(
            children: [
              Icon(icon, size: 20, color: c.tint),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  label,
                  style: TextStyle(
                    color: c.tint,
                    fontSize: 16,
                    letterSpacing: -0.3,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
