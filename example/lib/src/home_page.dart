import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';

import 'widgets/demo_theme.dart';

/// 首页：iOS「设置」风格的分组列表，标题固定在顶部。
class HomePage extends StatelessWidget {
  const HomePage({super.key});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: const DemoAppBar(title: 'fl_page_lifecycle'),
      body: ListView(
        padding: const EdgeInsets.fromLTRB(16, 20, 16, 40),
        children: [
          for (final section in _sections) ...[
            GroupedSection(
              header: section.title,
              footer: section.footer,
              separatorIndent: 57,
              children: [
                for (final entry in section.entries) _EntryRow(entry: entry),
              ],
            ),
            const SizedBox(height: 26),
          ],
        ],
      ),
    );
  }
}

class _EntryRow extends StatelessWidget {
  const _EntryRow({required this.entry});

  final _Entry entry;

  @override
  Widget build(BuildContext context) {
    final c = DemoColors.of(context);

    return InkWell(
      onTap: () => Navigator.of(context).pushNamed(entry.path),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 9, 12, 9),
        child: Row(
          children: [
            Container(
              width: 29,
              height: 29,
              decoration: BoxDecoration(
                color: entry.tint.of(c),
                borderRadius: BorderRadius.circular(7),
              ),
              child: Icon(entry.icon, size: 17, color: Colors.white),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    entry.title,
                    style: TextStyle(
                      color: c.label,
                      fontSize: 16,
                      letterSpacing: -0.3,
                    ),
                  ),
                  const SizedBox(height: 1),
                  Text(
                    entry.subtitle,
                    style: TextStyle(color: c.secondaryLabel, fontSize: 12.5),
                  ),
                ],
              ),
            ),
            const SizedBox(width: 8),
            Icon(
              CupertinoIcons.chevron_forward,
              size: 16,
              color: c.tertiaryLabel,
            ),
          ],
        ),
      ),
    );
  }
}

/// 图标底色，取自 iOS 系统色。
enum _Tint {
  blue,
  indigo,
  teal,
  green,
  orange,
  pink,
  purple,
  red,
  gray;

  Color of(DemoColors c) => switch (this) {
    _Tint.blue => c.tint,
    _Tint.indigo => c.indigo,
    _Tint.teal => c.teal,
    _Tint.green => c.green,
    _Tint.orange => c.orange,
    _Tint.pink => c.pink,
    _Tint.purple => c.purple,
    _Tint.red => c.red,
    _Tint.gray => c.gray,
  };
}

class _Section {
  const _Section(this.title, this.entries, {this.footer});

  final String title;
  final List<_Entry> entries;
  final String? footer;
}

class _Entry {
  const _Entry({
    required this.title,
    required this.subtitle,
    required this.icon,
    required this.tint,
    required this.path,
  });

  final String title;
  final String subtitle;
  final IconData icon;
  final _Tint tint;
  final String path;
}

const _sections = <_Section>[
  _Section('页面生命周期', footer: '每页右上角的「文档」可以查看这一项的用法。', [
    _Entry(
      title: 'FlPageLifecycleMixin',
      subtitle: '弹窗、跳转、路由栈批量操作',
      icon: CupertinoIcons.square_stack_3d_up,
      tint: _Tint.blue,
      path: '/FlPageLifecycleMixin',
    ),
    _Entry(
      title: 'PageView · TabBarView',
      subtitle: '按页码驱动子页可见性',
      icon: CupertinoIcons.rectangle_on_rectangle,
      tint: _Tint.indigo,
      path: '/PageViewPage',
    ),
    _Entry(
      title: 'IndexedStack',
      subtitle: 'ValueListenable 驱动，换页当场生效',
      icon: CupertinoIcons.layers,
      tint: _Tint.teal,
      path: '/IndexedStackPage',
    ),
    _Entry(
      title: '多个 Navigator',
      subtitle: 'FlRouteObserverProxy 接入嵌套路由栈',
      icon: CupertinoIcons.arrow_branch,
      tint: _Tint.green,
      path: '/NestedNavigatorPage',
    ),
    _Entry(
      title: 'FlPageLifecycleView',
      subtitle: '不混入 mixin，用回调拿到事件',
      icon: CupertinoIcons.viewfinder,
      tint: _Tint.orange,
      path: '/FlPageLifecycleView',
    ),
    _Entry(
      title: 'FlPageControllerMixin',
      subtitle: '把事件转发进 Controller',
      icon: CupertinoIcons.slider_horizontal_3,
      tint: _Tint.pink,
      path: '/FlPageControllerMixin',
    ),
  ]),
  _Section('单项能力', [
    _Entry(
      title: 'FlPageRouteMixin',
      subtitle: '只关心路由事件',
      icon: CupertinoIcons.arrow_right_arrow_left,
      tint: _Tint.purple,
      path: '/FlPageRouteMixin_one',
    ),
    _Entry(
      title: 'FlAppLifecycleMixin',
      subtitle: '只关心 App 前后台',
      icon: CupertinoIcons.device_phone_portrait,
      tint: _Tint.gray,
      path: '/FlAppLifecycleMixin',
    ),
    _Entry(
      title: 'FlAnimationLifecycleMixin',
      subtitle: '只关心路由转场动画',
      icon: CupertinoIcons.wand_stars,
      tint: _Tint.red,
      path: '/FlAnimationLifecycleMixin',
    ),
  ]),
  _Section('全局', [
    _Entry(
      title: 'FlPageTracker',
      subtitle: '所有页面切换的统一出口',
      icon: CupertinoIcons.chart_bar_alt_fill,
      tint: _Tint.blue,
      path: '/FlPageTracker',
    ),
    _Entry(
      title: 'FlStateEventBusMixin',
      subtitle: '页面内收发全局事件',
      icon: CupertinoIcons.antenna_radiowaves_left_right,
      tint: _Tint.orange,
      path: '/FlStateEventBusMixin',
    ),
  ]),
];
