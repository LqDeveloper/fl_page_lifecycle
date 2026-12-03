import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/material.dart';
import 'package:fl_page_lifecycle/fl_page_lifecycle.dart';

import 'widgets/demo_scaffold.dart';
import 'widgets/demo_theme.dart';
import 'widgets/lifecycle_log.dart';

/// `FlPageTracker` 演示页：路由变化（含 dialog / bottom sheet）、子页切换，
/// 以及它们各自的**停留时长**，全部从 `FlPageTracker` 这一条流出来；
/// `on<T>()` 按类型只取其中一类，页面顶部的「订阅」可以切换事件的族
/// （切换 / 停留 / 全部）和族内的主角（路由 / 页面 / 弹层 / 子页）。
/// 「跟踪开关」对应 `changeEventsEnabled` / `stayEventsEnabled`，两族可以分别关掉。
///
/// 本页**没有混入任何生命周期 mixin**——统一出口不要求页面侧做任何事：
/// `FlRouteObserver` 已经挂在 `MaterialApp` 上，底部的 `TabBarView` 用
/// `FlPageIndexScope` 包了子页，仅此而已。
class TrackerPage extends StatefulWidget {
  const TrackerPage({super.key});

  @override
  State<TrackerPage> createState() => _TrackerPageState();
}

class _TrackerPageState extends State<TrackerPage>
    with SingleTickerProviderStateMixin {
  final log = LifecycleLogController(name: 'TrackerPage');

  late final TabController _tabController = TabController(
    length: 3,
    vsync: this,
  );

  /// 订阅由自己持有、自己取消：流是全局的，不会随页面销毁自动结束。
  StreamSubscription<FlTrackEvent>? _subscription;

  /// 打开详情页。回来之后刷新一下：开关可能在详情页里被改过。
  Future<void> _openDetail() async {
    await Navigator.of(context).push(_DetailPage.route());
    if (mounted) {
      setState(() {});
    }
  }

  /// 「3 秒后 push」的定时器，页面销毁时取消。
  Timer? _delayedPush;

  /// 没有点击的导航（定时器、进 tab 自动弹的窗、推送）：from 只看最近那次按下
  /// 落的子页**此刻还在不在显示**。点完之后 3 秒内横滑切到别的 tab，from 是
  /// 页面自己的 path，不会是滑走的那个 tab；点一下新 tab 的内容，from 就是它。
  void _pushLater() {
    _delayedPush?.cancel();
    log.log('3 秒后 push', detail: '这 3 秒里横滑切 tab 试试');
    _delayedPush = Timer(const Duration(seconds: 3), () {
      if (!mounted) {
        return;
      }
      unawaited(_openDetail());
    });
  }

  _Family _family = _Family.both;
  _Subject _subject = _Subject.all;

  /// 当前传给 `on<T>()` 的类型名，显示在日志标题上。
  String _type = 'FlTrackEvent';

  @override
  void initState() {
    super.initState();
    _subscribe();
  }

  /// 按当前的选择重新订阅：`on<T>()` 的类型参数选哪一层，就收哪一类。
  /// 两族事件的层级是对称的，只有「全部」这一档跨族，用公共的根 [FlTrackEvent]。
  void _subscribe() {
    unawaited(_subscription?.cancel());
    final tracker = FlPageTracker.instance;
    final (String type, Stream<FlTrackEvent> stream) = switch ((
      _family,
      _subject,
    )) {
      (_Family.both, _) => ('FlTrackEvent', tracker.on<FlTrackEvent>()),
      (_Family.change, _Subject.all) => (
        'FlPageEvent',
        tracker.on<FlPageEvent>(),
      ),
      (_Family.change, _Subject.routes) => (
        'FlRouteChangeEvent',
        tracker.on<FlRouteChangeEvent>(),
      ),
      (_Family.change, _Subject.pages) => (
        'FlPageRouteChangeEvent',
        tracker.on<FlPageRouteChangeEvent>(),
      ),
      (_Family.change, _Subject.popups) => (
        'FlPopupRouteChangeEvent',
        tracker.on<FlPopupRouteChangeEvent>(),
      ),
      (_Family.change, _Subject.indexes) => (
        'FlPageIndexChangeEvent',
        tracker.on<FlPageIndexChangeEvent>(),
      ),
      (_Family.stay, _Subject.all) => (
        'FlPageStayEvent',
        tracker.on<FlPageStayEvent>(),
      ),
      (_Family.stay, _Subject.routes) => (
        'FlRouteStayEvent',
        tracker.on<FlRouteStayEvent>(),
      ),
      (_Family.stay, _Subject.pages) => (
        'FlPageRouteStayEvent',
        tracker.on<FlPageRouteStayEvent>(),
      ),
      (_Family.stay, _Subject.popups) => (
        'FlPopupRouteStayEvent',
        tracker.on<FlPopupRouteStayEvent>(),
      ),
      (_Family.stay, _Subject.indexes) => (
        'FlPageIndexStayEvent',
        tracker.on<FlPageIndexStayEvent>(),
      ),
    };
    _type = type;
    _subscription = stream.listen(_onEvent);
  }

  /// 两个开关是全局的：关掉的那一族从源头就不再产生，与本页订阅了什么无关。
  void _setChangeEnabled(bool value) {
    setState(() => FlPageTracker.instance.changeEventsEnabled = value);
    log.mark('changeEventsEnabled = $value');
  }

  void _setStayEnabled(bool value) {
    // 关：进行中的停留直接丢弃，不补发；开：此刻可见的页面从现在重新计时。
    setState(() => FlPageTracker.instance.stayEventsEnabled = value);
    log.mark('stayEventsEnabled = $value');
  }

  void _onFamilyChanged(_Family? family) {
    if (family == null || family == _family) return;
    setState(() {
      _family = family;
      _subscribe();
    });
    log.mark('订阅 $_type');
  }

  void _onSubjectChanged(_Subject? subject) {
    if (subject == null || subject == _subject) return;
    setState(() {
      _subject = subject;
      _subscribe();
    });
    log.mark('订阅 $_type');
  }

  void _onEvent(FlTrackEvent event) {
    // 统一上报只需要 event.toMap()；这里为了展示细节才按子类型分开。
    switch (event) {
      case FlPageRouteChangeEvent():
        log.log(
          '页面 ${event.action.name}',
          detail: '${_describe(event.from)} → ${_describe(event.to)}',
        );
      case FlPopupRouteChangeEvent():
        // 弹层关闭时带回的值在 result 里（push 时为 null）。
        final result = event.result == null ? '' : '，返回 ${event.result}';
        log.log(
          '弹层 ${event.action.name}',
          detail: '${_describe(event.from)} → ${_describe(event.to)}$result',
        );
      case FlPageIndexChangeEvent():
        // 一行只说一件事：从哪一页切到了哪一页。
        log.log('切换 Tab', detail: '${event.from.path} → ${event.to.path}');
      case FlPageRouteStayEvent():
        log.log('停留 页面', detail: _stay(_describe(event.route), event));
      case FlPopupRouteStayEvent():
        log.log('停留 弹层', detail: _stay(_describe(event.route), event));
      case FlPageIndexStayEvent():
        log.log('停留 Tab', detail: _stay(event.path, event));
    }
  }

  /// 停留事件在结束时才发出：谁、看了多久、为什么结束。
  static String _stay(String who, FlPageStayEvent event) {
    final seconds = (event.duration.inMilliseconds / 1000).toStringAsFixed(1);
    return '$who · ${seconds}s（${event.reason.name}）';
  }

  /// 普通页面只显示名字，弹层在后面标一下类别，如 `confirm_dialog（dialog）`。
  ///
  /// 显示路由的 path：停在某个 tab 上时是路由 path 拼上 tab 的 path，在本页切到
  /// follow 再打开详情页，from 是 `/FlPageTracker/follow`。
  static String _describe(FlRouteInfo? route) {
    if (route == null) {
      return '无';
    }
    final name = route.path ?? route.name ?? '未命名';
    return route.isPopup ? '$name（${route.kind.name}）' : name;
  }

  @override
  void dispose() {
    // 开关挂在全局单例上，演示完恢复默认，别把「关着」带到别的页面去。
    FlPageTracker.instance
      ..changeEventsEnabled = true
      ..stayEventsEnabled = true;
    unawaited(_subscription?.cancel());
    _delayedPush?.cancel();
    _tabController.dispose();
    log.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return DemoScaffold(
      doc: 'tracker_page',
      title: 'FlPageTracker',
      hint:
          '路由、弹层、Tab 的切换和各自的停留时长都从同一条流出来，页面不用混入'
          '任何东西。停留在离开时发出；两族事件可以用开关分别关掉，'
          '也可以用 on<T>() 只订阅其中一类。',
      log: log,
      logTitle: '日志 · on<$_type>()',
      actions: [
        DemoAction(
          icon: CupertinoIcons.arrow_up_right_square,
          label: 'push 页面（页面自己的按钮）',
          onTap: _openDetail,
        ),
        DemoAction(
          icon: CupertinoIcons.timer,
          label: '3 秒后 push（没有点击的导航）',
          onTap: _pushLater,
        ),
        DemoAction(
          icon: CupertinoIcons.chat_bubble,
          label: 'dialog',
          onTap: () => showCupertinoDialog<String>(
            context: context,
            // 弹层的名字用 Flutter 自带的 routeSettings 起。
            routeSettings: const RouteSettings(name: 'confirm_dialog'),
            builder: (context) => CupertinoAlertDialog(
              title: const Text('confirm_dialog'),
              content: const Text('关闭后看日志里的 pop、带回的返回值和这次停了多久。'),
              actions: [
                CupertinoDialogAction(
                  onPressed: () => Navigator.of(context).pop('cancel'),
                  child: const Text('取消'),
                ),
                CupertinoDialogAction(
                  isDefaultAction: true,
                  onPressed: () => Navigator.of(context).pop('ok'),
                  child: const Text('确定'),
                ),
              ],
            ),
          ),
        ),
        DemoAction(
          icon: CupertinoIcons.arrow_down_to_line,
          label: 'bottom sheet',
          onTap: () => showModalBottomSheet<void>(
            context: context,
            routeSettings: const RouteSettings(name: 'share_sheet'),
            builder: (_) => const SizedBox(
              height: 120,
              child: Center(child: Text('share_sheet')),
            ),
          ),
        ),
      ],
      extra: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          // 两个全局开关并排放一行，给下面的日志多留点地方。
          Card(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12),
              child: Row(
                children: [
                  Expanded(
                    child: _SwitchCell(
                      label: '跟踪切换',
                      value: FlPageTracker.instance.changeEventsEnabled,
                      onChanged: _setChangeEnabled,
                    ),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: _SwitchCell(
                      label: '跟踪停留',
                      value: FlPageTracker.instance.stayEventsEnabled,
                      onChanged: _setStayEnabled,
                    ),
                  ),
                ],
              ),
            ),
          ),
          const SizedBox(height: 14),
          const GroupedHeader(text: '订阅 · 事件'),
          _Segments<_Family>(
            value: _family,
            labels: {for (final f in _Family.values) f: f.label},
            onChanged: _onFamilyChanged,
          ),
          const SizedBox(height: 10),
          // 「全部」跨了两族，只有公共的根 FlTrackEvent 这一档，不再细分。
          IgnorePointer(
            ignoring: _family == _Family.both,
            child: Opacity(
              opacity: _family == _Family.both ? 0.4 : 1,
              child: _Segments<_Subject>(
                value: _subject,
                labels: {for (final s in _Subject.values) s: s.label},
                onChanged: _onSubjectChanged,
              ),
            ),
          ),
          const SizedBox(height: 18),
          const GroupedHeader(text: 'TabBarView（子页 path：/feed、/follow、/other）'),
          DemoSegmentedTabBar(
            controller: _tabController,
            tabs: const ['feed', 'follow', 'other'],
          ),
          const SizedBox(height: 10),
          Card(
            child: SizedBox(
              height: 88,
              child: TabBarView(
                controller: _tabController,
                children: FlPageIndexScope.wrapChildren(
                  controller: _tabController,
                  // path 是标识，事件里拼成 /FlPageTracker/feed；names 只是别名。
                  paths: const ['/feed', '/follow', '/other'],
                  names: const ['推荐', '关注', null],
                  children: const [_TabBody(), _TabBody(), _TabBody()],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// tab 的内容：把这一页自己读到的 `pagePath` / `pageName` 显示出来。
///
/// 混入 [FlPageLifecycleMixin] 只是为了读这两个值，不需要开 `observePageIndex`。
/// 读到的 path 与日志里事件的 `path` 是同一个值：`/FlPageTracker/feed`。
class _TabBody extends StatefulWidget {
  const _TabBody();

  @override
  State<_TabBody> createState() => _TabBodyState();
}

class _TabBodyState extends State<_TabBody> with FlPageLifecycleMixin {
  /// 从子页**里面**发起的跳转：日志里 from 带上本页的 path
  /// （`/FlPageTracker/follow`）。上面「操作」里那个按钮是页面自己的，
  /// from 只是 `/FlPageTracker`。
  void _pushFromTab() {
    unawaited(Navigator.of(context).push(_DetailPage.route()));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      mainAxisAlignment: MainAxisAlignment.center,
      children: [
        Text(
          'pagePath: $pagePath    pageName: $pageName',
          style: theme.textTheme.bodySmall?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
        CupertinoButton(
          padding: const EdgeInsets.symmetric(horizontal: 8),
          minimumSize: const Size(0, 32),
          onPressed: _pushFromTab,
          child: const Text('从子页里 push', style: TextStyle(fontSize: 14)),
        ),
      ],
    );
  }
}

/// 一个开关：左边名字，右边缩小一号的 `CupertinoSwitch`。
/// 详情页 `/tracker/detail`。带一个「跟踪切换」开关：关着时从 tracker 页离开、
/// 在这里打开、再返回，看返回事件的 `to` 是不是离开时的那个子页。
class _DetailPage extends StatefulWidget {
  const _DetailPage();

  static Route<void> route() => MaterialPageRoute<void>(
    settings: const RouteSettings(name: '/tracker/detail'),
    builder: (_) => const _DetailPage(),
  );

  @override
  State<_DetailPage> createState() => _DetailPageState();
}

class _DetailPageState extends State<_DetailPage> {
  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: const DemoAppBar(title: '/tracker/detail'),
      body: SafeArea(
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            children: [
              Card(
                child: Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: _SwitchCell(
                    label: '跟踪切换',
                    value: FlPageTracker.instance.changeEventsEnabled,
                    onChanged: (value) => setState(
                      () => FlPageTracker.instance.changeEventsEnabled = value,
                    ),
                  ),
                ),
              ),
              const Expanded(child: Center(child: Text('返回上一页查看日志'))),
            ],
          ),
        ),
      ),
    );
  }
}

class _SwitchCell extends StatelessWidget {
  const _SwitchCell({
    required this.label,
    required this.value,
    required this.onChanged,
  });

  final String label;
  final bool value;
  final ValueChanged<bool> onChanged;

  @override
  Widget build(BuildContext context) {
    return SizedBox(
      height: 44,
      child: Row(
        children: [
          Expanded(child: Text(label, style: const TextStyle(fontSize: 15))),
          Transform.scale(
            scale: 0.8,
            alignment: Alignment.centerRight,
            child: CupertinoSwitch(value: value, onChanged: onChanged),
          ),
        ],
      ),
    );
  }
}

class _Segments<T extends Object> extends StatelessWidget {
  const _Segments({
    required this.value,
    required this.labels,
    required this.onChanged,
  });

  final T value;
  final Map<T, String> labels;
  final ValueChanged<T?> onChanged;

  @override
  Widget build(BuildContext context) {
    return CupertinoSlidingSegmentedControl<T>(
      groupValue: value,
      onValueChanged: onChanged,
      children: {
        for (final MapEntry(:key, value: label) in labels.entries)
          key: Padding(
            padding: const EdgeInsets.symmetric(vertical: 6),
            child: Text(label, style: const TextStyle(fontSize: 13)),
          ),
      },
    );
  }
}

/// 订阅哪一族事件。
enum _Family {
  /// 切换与停留都要：`on<FlTrackEvent>()`。
  both('全部'),

  /// 页面切换：`FlPageEvent` 这一支，切换发生时发出。
  change('切换'),

  /// 停留时长：`FlPageStayEvent` 这一支，停留结束时发出。
  stay('停留');

  const _Family(this.label);

  final String label;
}

/// 族内按事件的主角再分的五档，两族一一对应。
enum _Subject {
  all('全部'),
  routes('路由'),
  pages('页面'),
  popups('弹层'),
  indexes('子页');

  const _Subject(this.label);

  final String label;
}
