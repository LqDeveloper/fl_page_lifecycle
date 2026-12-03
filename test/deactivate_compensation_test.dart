import 'package:flutter/material.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:fl_page_lifecycle/fl_page_lifecycle.dart';

/// 「Widget 被移出树时补发 pause / stop」的时机契约：补发发生在 `State.deactivate`，
/// 而不是 `State.dispose`。
///
/// 差别在于宿主回调里能做什么。`dispose` 时 Element 已是 defunct：`setState` 会撞
/// `markNeedsBuild` 的断言（`mounted` 此刻仍为 true，拦不住），用 `context` 查
/// `InheritedWidget` 也会抛。`deactivate` 时两者都合法。
///
/// 这不是边角情况——`PageView` / `TabBarView` 不保活的子页被翻走时，旧页在提交
/// 翻页之前就被回收，它的 pause / stop 全部来自这次补发。
void main() {
  final log = <String>[];

  setUp(log.clear);

  group('补发的 pause / stop 里可以 setState、可以用 context 查依赖', () {
    testWidgets('PageView 不保活的子页被翻走：旧页的 stop 里 setState 不抛异常', (tester) async {
      final controller = PageController();
      addTearDown(controller.dispose);
      await tester.pumpWidget(
        MaterialApp(
          navigatorObservers: <NavigatorObserver>[FlRouteObserver()],
          home: PageView.builder(
            controller: controller,
            itemCount: 4,
            itemBuilder: FlPageIndexScope.wrapItemBuilder(
              controller: controller,
              builder: (_, index) => _PageHost('p$index', log, inScope: true),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      log.clear();

      await tester.fling(find.byType(PageView), const Offset(-400, 0), 1200);
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(log.where((line) => line.startsWith('p0:')), <String>[
        'p0:onPagePause:light',
        'p0:onPageStop:light',
      ]);

      log.clear();
      controller.jumpToPage(3);
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(log.where((line) => line.startsWith('p1:')), <String>[
        'p1:onPagePause:light',
        'p1:onPageStop:light',
      ]);
    });
  });

  group('GlobalKey 换父节点', () {
    testWidgets('同一个路由内挪动：先收到一对 pause / stop，随后重新 start / resume', (
      tester,
    ) async {
      final key = GlobalKey();
      final left = ValueNotifier<bool>(true);
      addTearDown(left.dispose);
      await tester.pumpWidget(
        MaterialApp(
          navigatorObservers: <NavigatorObserver>[FlRouteObserver()],
          home: ValueListenableBuilder<bool>(
            valueListenable: left,
            builder: (_, isLeft, _) {
              final host = _PageHost('moved', log, key: key);
              return Row(
                children: <Widget>[
                  Expanded(child: isLeft ? host : const SizedBox.shrink()),
                  // 多包一层，确保是「换父节点」而不是同一个父节点下换位置。
                  Expanded(
                    child: isLeft
                        ? const SizedBox.shrink()
                        : Center(child: host),
                  ),
                ],
              );
            },
          ),
        ),
      );
      await tester.pumpAndSettle();
      final state = key.currentState! as _PageHostState;
      expect(state.isPageAppeared, isTrue);
      log.clear();

      left.value = false;
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(
        identical(key.currentState, state),
        isTrue,
        reason: 'GlobalKey 应复用同一个 State，而不是销毁重建',
      );
      expect(log, <String>[
        'moved:onPagePause:light',
        'moved:onPageStop:light',
        'moved:onPageStart',
        'moved:onPageResume',
      ]);
      expect(state.isPageAppeared, isTrue);
      expect(state.isPageResumed, isTrue);
    });

    testWidgets('FlPageRouteMixin 同样先 stop 后 start', (tester) async {
      final key = GlobalKey();
      final left = ValueNotifier<bool>(true);
      addTearDown(left.dispose);
      await tester.pumpWidget(
        MaterialApp(
          navigatorObservers: <NavigatorObserver>[FlRouteObserver()],
          home: ValueListenableBuilder<bool>(
            valueListenable: left,
            builder: (_, isLeft, _) {
              final host = _RouteHost(log, key: key);
              return Row(
                children: <Widget>[
                  Expanded(child: isLeft ? host : const SizedBox.shrink()),
                  Expanded(
                    child: isLeft
                        ? const SizedBox.shrink()
                        : Center(child: host),
                  ),
                ],
              );
            },
          ),
        ),
      );
      await tester.pumpAndSettle();
      log.clear();

      left.value = false;
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(log, <String>[
        'route:onRoutePause:light',
        'route:onRouteStop:light',
        'route:onRouteStart',
        'route:onRouteResume',
      ]);
    });
  });

  testWidgets('被移出树只补发一次：deactivate 发过之后 dispose 不再重复', (tester) async {
    await tester.pumpWidget(
      MaterialApp(
        navigatorObservers: <NavigatorObserver>[FlRouteObserver()],
        home: _PageHost('once', log, logAll: true),
      ),
    );
    await tester.pumpAndSettle();
    log.clear();

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();

    expect(tester.takeException(), isNull);
    expect(log, <String>[
      'once:onPagePause:light',
      'once:onPageStop:light',
      'once:onPageDispose',
    ]);
  });

  testWidgets('保护只限于同步分发回调的那一段：销毁之后再 setState 仍然报错', (tester) async {
    final key = GlobalKey();
    await tester.pumpWidget(
      MaterialApp(
        navigatorObservers: <NavigatorObserver>[FlRouteObserver()],
        home: _PageHost('late', log, key: key),
      ),
    );
    await tester.pumpAndSettle();
    final state = key.currentState! as _PageHostState;

    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);

    // 模拟「异步回来才 setState」：这是真实的泄漏信号，不该被本库吞掉。
    expect(() => state.lateSetState(), throwsFlutterError);
  });
}

/// 在 pause / stop 里同时做两件 `dispose` 阶段做不了的事：`setState` 与依赖查找。
class _PageHost extends StatefulWidget {
  const _PageHost(
    this.tag,
    this.log, {
    super.key,
    this.inScope = false,
    this.logAll = false,
  });

  final String tag;
  final List<String> log;
  final bool inScope;
  final bool logAll;

  @override
  State<_PageHost> createState() => _PageHostState();
}

class _PageHostState extends State<_PageHost>
    with FlPageLifecycleMixin<_PageHost> {
  int _rebuilds = 0;

  @override
  bool get observePageIndex => widget.inScope;

  void _touch(String event) {
    final brightness = Theme.of(context).brightness;
    if (mounted) {
      setState(() => _rebuilds++);
    }
    widget.log.add('${widget.tag}:$event:${brightness.name}');
  }

  @override
  void onPageStart() => widget.log.add('${widget.tag}:onPageStart');

  @override
  void onPageResume() => widget.log.add('${widget.tag}:onPageResume');

  @override
  void onPagePause() => _touch('onPagePause');

  @override
  void onPageStop() => _touch('onPageStop');

  @override
  void onPageDispose() {
    if (widget.logAll) {
      widget.log.add('${widget.tag}:onPageDispose');
    }
  }

  /// 供测试在 State 销毁之后调用。
  void lateSetState() => setState(() => _rebuilds++);

  @override
  Widget build(BuildContext context) => Text('${widget.tag} $_rebuilds');
}

class _RouteHost extends StatefulWidget {
  const _RouteHost(this.log, {super.key});

  final List<String> log;

  @override
  State<_RouteHost> createState() => _RouteHostState();
}

class _RouteHostState extends State<_RouteHost>
    with FlPageRouteMixin<_RouteHost> {
  int _rebuilds = 0;

  void _touch(String event) {
    final brightness = Theme.of(context).brightness;
    if (mounted) {
      setState(() => _rebuilds++);
    }
    widget.log.add('route:$event:${brightness.name}');
  }

  @override
  void onRouteStart() => widget.log.add('route:onRouteStart');

  @override
  void onRouteResume() => widget.log.add('route:onRouteResume');

  @override
  void onRoutePause() => _touch('onRoutePause');

  @override
  void onRouteStop() => _touch('onRouteStop');

  @override
  Widget build(BuildContext context) => Text('route $_rebuilds');
}
