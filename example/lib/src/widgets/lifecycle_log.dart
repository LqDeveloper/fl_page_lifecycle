import 'package:flutter/material.dart';
import 'package:flutter/scheduler.dart';
import 'package:fl_page_lifecycle/fl_page_lifecycle.dart';

import 'demo_theme.dart';

/// 日志里一行的种类，决定它的颜色。
enum LogKind {
  /// 点了某个操作：日志里的分段标题，后面跟着这次操作引出的事件。
  mark,

  /// 变得可见 / 可交互：start、resume。
  shown,

  /// 被遮住 / 离开：pause、stop。
  hidden,

  /// 转场动画。
  animation,

  /// App 前后台。
  app,

  /// init、contextReady 这类只发一次的准备事件。
  setup,

  /// 其余自定义消息（收到事件、读到的状态……）。
  info,
}

/// 日志里的一行。
class LifecycleLogEntry {
  LifecycleLogEntry({
    required this.kind,
    required this.label,
    this.detail,
    this.tag,
  }) : time = DateTime.now();

  final LogKind kind;

  /// 展示的文字：事件用短名（`start`、`enterEnd`），分段标题用操作名。
  final String label;

  /// 补充说明，灰色小字。
  final String? detail;

  /// 来源，多个页面共用一份日志时用来区分是谁发的。
  final String? tag;

  final DateTime time;

  String get clock {
    String two(int n) => n.toString().padLeft(2, '0');
    return '${two(time.hour)}:${two(time.minute)}:${two(time.second)}';
  }
}

/// 回调名 → 日志里的短名。
///
/// 去掉 `onPage` / `onRoute` 这些前缀之后，一行只剩真正有信息量的那个词，
/// 一眼就能扫出 start → resume → pause → stop 的节奏。
const _shortNames = <String, String>{
  'onPageInit': 'init',
  'onPageContextReady': 'contextReady',
  'onPagePostFrame': 'postFrame',
  'onPageReassemble': 'reassemble',
  'onPageStart': 'start',
  'onPageResume': 'resume',
  'onPagePause': 'pause',
  'onPageStop': 'stop',
  'onPageDispose': 'dispose',
  'onPageEnterAnimationStart': 'enterStart',
  'onPageEnterAnimationEnd': 'enterEnd',
  'onPageLeaveAnimationStart': 'leaveStart',
  'onPageLeaveAnimationEnd': 'leaveEnd',
  'onAppResume': 'app resumed',
  'onAppInactive': 'app inactive',
  'onAppPause': 'app paused',
  'onAppForeground': 'foreground',
  'onAppBackground': 'background',
  'onRouteStart': 'start',
  'onRouteResume': 'resume',
  'onRoutePause': 'pause',
  'onRouteStop': 'stop',
  'onRouteParam': 'routeParam',
};

LogKind _kindOf(String event) {
  if (event.contains('Animation')) return LogKind.animation;
  if (event.startsWith('onApp')) return LogKind.app;
  if (event.endsWith('Start') || event.endsWith('Resume')) return LogKind.shown;
  if (event.endsWith('Pause') || event.endsWith('Stop')) return LogKind.hidden;
  if (_shortNames.containsKey(event)) return LogKind.setup;
  return LogKind.info;
}

/// 一块日志面板的数据源。同时 `debugPrint` 到终端，两边看到的是同一份内容。
class LifecycleLogController extends ChangeNotifier {
  LifecycleLogController({required this.name, this.maxEntries = 200});

  /// 终端输出的前缀。
  final String name;

  /// 最多保留多少行，超出后丢掉最旧的。
  final int maxEntries;

  final List<LifecycleLogEntry> entries = <LifecycleLogEntry>[];

  /// 记一个生命周期事件或一条消息。
  ///
  /// [event] 是回调名（`onPageStart`）时自动换成短名并上色；其余文字原样显示。
  void log(String event, {String? detail, String? tag}) {
    _add(
      LifecycleLogEntry(
        kind: _kindOf(event),
        label: _shortNames[event] ?? event,
        detail: detail,
        tag: tag,
      ),
    );
  }

  /// 记一个分段标题：用户点了 [action]。之后的事件都归在它下面。
  void mark(String action) {
    _add(LifecycleLogEntry(kind: LogKind.mark, label: action));
  }

  void clear() {
    entries.clear();
    _notify();
  }

  void _add(LifecycleLogEntry entry) {
    entries.add(entry);
    if (entries.length > maxEntries) {
      entries.removeAt(0);
    }
    final source = entry.tag == null ? name : '$name/${entry.tag}';
    debugPrint(
      entry.kind == LogKind.mark
          ? '[$name] ── ${entry.label}'
          : '[$source] ${entry.label}'
                '${entry.detail == null ? '' : '  ${entry.detail}'}',
    );
    _notify();
  }

  /// `init` / `contextReady` 是在 build 期间发出的，此时直接通知会让面板撞上
  /// 「构建期间 markNeedsBuild」，推到帧末再刷新。
  void _notify() {
    if (SchedulerBinding.instance.schedulerPhase ==
        SchedulerPhase.persistentCallbacks) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!_disposed) notifyListeners();
      });
    } else {
      notifyListeners();
    }
  }

  bool _disposed = false;

  @override
  void dispose() {
    _disposed = true;
    super.dispose();
  }
}

/// 四个可见性事件。
///
/// 只演示「按页码 / 按路由显示与隐藏」的页面（PageView、IndexedStack、多
/// Navigator）把 [DemoLogMixin.loggedStates] 设成它，免得 init、动画这些事件
/// 冲淡 start / stop 的配对。想看全部事件请去 `FlPageLifecycleMixin` 那一页。
const visibilityStates = <FlLifecycleState>{
  FlLifecycleState.onPageStart,
  FlLifecycleState.onPageResume,
  FlLifecycleState.onPagePause,
  FlLifecycleState.onPageStop,
};

/// 把 `FlPageLifecycleMixin` 的事件接到 [log] 上。
///
/// `onLifecycleStateChanged` 会收到 18 个事件中的每一个，不必逐个覆写回调。
mixin DemoLogMixin<T extends StatefulWidget>
    on State<T>, FlPageLifecycleMixin<T> {
  LifecycleLogController get log;

  /// 多个页面共用一份日志时，用它区分来源。
  String? get logTag => null;

  /// 只记录这些事件；为 null（默认）表示全记。
  Set<FlLifecycleState>? get loggedStates => null;

  @override
  void onLifecycleStateChanged(FlLifecycleState state) {
    super.onLifecycleStateChanged(state);
    final allowed = loggedStates;
    if (allowed != null && !allowed.contains(state)) {
      return;
    }
    log.log(state.name, tag: logTag);
  }
}

/// 每种事件左侧圆点的颜色。
Color _dotColor(LogKind kind, DemoColors c) => switch (kind) {
  LogKind.shown => c.green,
  LogKind.hidden => c.orange,
  LogKind.animation => c.tint,
  LogKind.app => c.purple,
  LogKind.setup => c.tertiaryLabel,
  LogKind.info => c.indigo,
  LogKind.mark => c.secondaryLabel,
};

/// 实时日志：一个 iOS 分组，一行一条事件，新的一行追加在底部并自动滚到最新。
class LifecycleLogPanel extends StatefulWidget {
  const LifecycleLogPanel({super.key, required this.controller, this.title});

  final LifecycleLogController controller;

  /// 分组标题，默认「日志」。
  final String? title;

  @override
  State<LifecycleLogPanel> createState() => _LifecycleLogPanelState();
}

class _LifecycleLogPanelState extends State<LifecycleLogPanel> {
  final _scrollController = ScrollController();

  @override
  void initState() {
    super.initState();
    widget.controller.addListener(_scrollToEnd);
  }

  @override
  void dispose() {
    widget.controller.removeListener(_scrollToEnd);
    _scrollController.dispose();
    super.dispose();
  }

  /// 事件是在 build 之外发出的，等下一帧列表长出来了再滚。
  void _scrollToEnd() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_scrollController.hasClients) return;
      _scrollController.animateTo(
        _scrollController.position.maxScrollExtent,
        duration: const Duration(milliseconds: 200),
        curve: Curves.easeOut,
      );
    });
  }

  @override
  Widget build(BuildContext context) {
    final c = DemoColors.of(context);

    return ListenableBuilder(
      listenable: widget.controller,
      builder: (context, _) {
        final entries = widget.controller.entries;
        final count = entries.where((e) => e.kind != LogKind.mark).length;
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            GroupedHeader(
              text: count == 0
                  ? (widget.title ?? '日志')
                  : '${widget.title ?? '日志'} · $count',
              trailing: entries.isEmpty
                  ? null
                  : GestureDetector(
                      onTap: widget.controller.clear,
                      behavior: HitTestBehavior.opaque,
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 8),
                        child: Text(
                          '清空',
                          style: TextStyle(color: c.tint, fontSize: 13),
                        ),
                      ),
                    ),
            ),
            Expanded(
              child: ClipRRect(
                borderRadius: BorderRadius.circular(10),
                child: ColoredBox(
                  color: c.cell,
                  child: entries.isEmpty
                      ? Center(
                          child: Text(
                            '操作一下，事件会显示在这里',
                            style: TextStyle(
                              color: c.secondaryLabel,
                              fontSize: 15,
                            ),
                          ),
                        )
                      : ListView.builder(
                          controller: _scrollController,
                          padding: EdgeInsets.zero,
                          itemCount: entries.length,
                          itemBuilder: (context, i) {
                            final entry = entries[i];
                            if (entry.kind == LogKind.mark) {
                              return _MarkRow(entry: entry);
                            }
                            // 分段标题下的第一行不画分隔线。
                            final divided =
                                i > 0 && entries[i - 1].kind != LogKind.mark;
                            return _EventRow(entry: entry, divided: divided);
                          },
                        ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

/// 分段标题：用户点了什么，右侧是时间。
class _MarkRow extends StatelessWidget {
  const _MarkRow({required this.entry});

  final LifecycleLogEntry entry;

  @override
  Widget build(BuildContext context) {
    final c = DemoColors.of(context);
    final style = TextStyle(color: c.secondaryLabel, fontSize: 12);
    return ColoredBox(
      color: c.background.withValues(alpha: 0.6),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 6, 16, 6),
        child: Row(
          children: [
            Expanded(
              child: Text.rich(
                TextSpan(
                  children: [
                    const TextSpan(text: '点了 '),
                    TextSpan(
                      text: entry.label,
                      style: TextStyle(
                        color: c.label,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
                style: style,
              ),
            ),
            Text(
              entry.clock,
              style: style.copyWith(
                fontFeatures: const [FontFeature.tabularFigures()],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// 一条事件：● start ……… L0。
class _EventRow extends StatelessWidget {
  const _EventRow({required this.entry, required this.divided});

  final LifecycleLogEntry entry;

  /// 上方是否画分隔线。
  final bool divided;

  @override
  Widget build(BuildContext context) {
    final c = DemoColors.of(context);
    final strong = entry.kind == LogKind.shown || entry.kind == LogKind.hidden;
    final dim = entry.kind == LogKind.setup;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (divided)
          const Padding(padding: EdgeInsets.only(left: 34), child: Hairline()),
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 9, 16, 9),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(top: 6),
                child: Container(
                  width: 8,
                  height: 8,
                  decoration: BoxDecoration(
                    color: _dotColor(entry.kind, c),
                    shape: BoxShape.circle,
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text.rich(
                  TextSpan(
                    children: [
                      TextSpan(
                        text: entry.label,
                        style: TextStyle(
                          color: dim ? c.secondaryLabel : c.label,
                          fontWeight: strong
                              ? FontWeight.w600
                              : FontWeight.w400,
                        ),
                      ),
                      if (entry.detail != null)
                        TextSpan(
                          text: '  ${entry.detail}',
                          style: TextStyle(
                            color: c.secondaryLabel,
                            fontSize: 13,
                          ),
                        ),
                    ],
                  ),
                  style: const TextStyle(
                    fontSize: 15,
                    height: 1.3,
                    letterSpacing: -0.2,
                  ),
                ),
              ),
              if (entry.tag != null) ...[
                const SizedBox(width: 12),
                Padding(
                  padding: const EdgeInsets.only(top: 1),
                  child: Text(
                    entry.tag!,
                    style: TextStyle(color: c.secondaryLabel, fontSize: 13),
                  ),
                ),
              ],
            ],
          ),
        ),
      ],
    );
  }
}
