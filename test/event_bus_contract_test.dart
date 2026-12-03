import 'dart:async';

import 'package:flutter/material.dart';

import 'package:flutter_test/flutter_test.dart';

import 'package:fl_page_lifecycle/fl_page_lifecycle.dart';

/// 事件总线的几条契约：销毁后的订阅被忽略、同步总线允许回调里再发事件、
/// 自带 controller 必须是广播流、按运行时类型投递。
void main() {
  tearDown(FlGlobalEventBus.destroy);

  group('FlStateEventBusMixin', () {
    testWidgets('页面销毁之后再 observeEvent：订阅被忽略，回调不再执行', (tester) async {
      FlGlobalEventBus.configure(FlEventBus(sync: true));
      await tester.pumpWidget(const _LateSubscriber());
      final state = tester.state<_LateSubscriberState>(
        find.byType(_LateSubscriber),
      );
      await tester.pumpWidget(const SizedBox.shrink());

      // 模拟异步回调回来时页面已经关了。debug 下断言报错，release 下静默忽略。
      expect(state.subscribeLater, throwsAssertionError);

      FlGlobalEventBus.dispatchEvent(_Ping());
      FlGlobalEventBus.dispatchEvent(_Ping());

      expect(state.received, 0, reason: '已销毁的页面不该再收到任何事件');
    });
  });

  group('FlEventBus', () {
    test('同步总线：回调里再 fire，新事件在当前事件派发完之后送达', () {
      final bus = FlEventBus(sync: true);
      addTearDown(bus.destroy);
      final log = <String>[];

      final s1 = bus.on<_Ping>().listen((_) {
        log.add('a:ping');
        bus.fire(_Pong());
        log.add('a:after-fire');
      });
      final s2 = bus.on<_Ping>().listen((_) => log.add('b:ping'));
      final s3 = bus.on<_Pong>().listen((_) => log.add('c:pong'));
      addTearDown(s1.cancel);
      addTearDown(s2.cancel);
      addTearDown(s3.cancel);

      expect(() => bus.fire(_Ping()), returnsNormally);
      expect(log, <String>['a:ping', 'a:after-fire', 'b:ping', 'c:pong']);
    });

    test('同步总线：派发结束后状态复位，下一次 fire 照常同步送达', () {
      final bus = FlEventBus(sync: true);
      addTearDown(bus.destroy);
      final log = <String>[];
      final sub = bus.on<_Ping>().listen((_) => log.add('ping'));
      addTearDown(sub.cancel);

      bus.fire(_Ping());
      bus.fire(_Ping());

      expect(log, <String>['ping', 'ping']);
    });

    test('同步总线：互相触发的环在 64 层处断开，抛 StateError 而不是卡死', () {
      final errors = <Object>[];
      var pings = 0;
      var pongs = 0;
      runZonedGuarded(() {
        final bus = FlEventBus(sync: true);
        final s1 = bus.on<_Ping>().listen((_) {
          pings++;
          bus.fire(_Pong());
        });
        final s2 = bus.on<_Pong>().listen((_) {
          pongs++;
          bus.fire(_Ping());
        });

        bus.fire(_Ping());

        unawaited(s1.cancel());
        unawaited(s2.cancel());
        unawaited(bus.destroy());
      }, (error, _) => errors.add(error));

      expect(errors, hasLength(1));
      expect(errors.single, isA<StateError>());
      // 第 0 层是外部发起的 ping，之后 1..64 层交替 pong/ping，第 65 层被拒。
      expect(pings + pongs, 65);
    });

    test('同步总线：环被截断后状态复位，下一次 fire 照常送达', () {
      final errors = <Object>[];
      final log = <String>[];
      runZonedGuarded(() {
        final bus = FlEventBus(sync: true);
        var loop = true;
        final s1 = bus.on<_Ping>().listen((_) {
          log.add('ping');
          if (loop) bus.fire(_Ping());
        });

        bus.fire(_Ping());
        loop = false;
        log.clear();
        bus.fire(_Ping());

        unawaited(s1.cancel());
        unawaited(bus.destroy());
      }, (error, _) => errors.add(error));

      expect(errors, hasLength(1));
      expect(log, <String>['ping']);
    });

    test('同步总线：一个回调里连发很多事件只算一层，不会被截断', () {
      final bus = FlEventBus(sync: true);
      addTearDown(bus.destroy);
      var pongs = 0;
      final s1 = bus.on<_Ping>().listen((_) {
        for (var i = 0; i < 1000; i++) {
          bus.fire(_Pong());
        }
      });
      final s2 = bus.on<_Pong>().listen((_) => pongs++);
      addTearDown(s1.cancel);
      addTearDown(s2.cancel);

      bus.fire(_Ping());

      expect(pongs, 1000);
    });

    test('异步总线：互相触发的环同样在 64 层处断开，不会卡死事件循环', () async {
      final errors = <Object>[];
      var rounds = 0;
      var timerRan = false;
      await runZonedGuarded(() async {
        final bus = FlEventBus();
        final s1 = bus.on<_Ping>().listen((_) {
          rounds++;
          bus.fire(_Pong());
        });
        final s2 = bus.on<_Pong>().listen((_) {
          rounds++;
          bus.fire(_Ping());
        });

        bus.fire(_Ping());
        // 环没被截断的话微任务永远清不空，这个 Timer 一次都跑不到。
        await Future<void>.delayed(
          const Duration(milliseconds: 10),
          () => timerRan = true,
        );

        await s1.cancel();
        await s2.cancel();
        await bus.destroy();
      }, (error, _) => errors.add(error));

      expect(timerRan, isTrue);
      expect(errors, hasLength(1));
      expect(errors.single, isA<StateError>());
      expect(rounds, 65);
    });

    test('异步总线：环断开之后外部再 fire，层数不被上一轮带偏', () async {
      final errors = <Object>[];
      var delivered = 0;
      await runZonedGuarded(() async {
        final bus = FlEventBus();
        var loop = true;
        final s1 = bus.on<_Ping>().listen((_) {
          if (loop) bus.fire(_Ping());
        });
        bus.fire(_Ping());
        await Future<void>.delayed(Duration.zero);
        loop = false;

        final s2 = bus.on<_Pong>().listen((_) => delivered++);
        // 远多于 64 次：每次都是外部发起的第 0 层事件，不该累计。
        for (var i = 0; i < 200; i++) {
          bus.fire(_Pong());
          await Future<void>.delayed(Duration.zero);
        }

        await s1.cancel();
        await s2.cancel();
        await bus.destroy();
      }, (error, _) => errors.add(error));

      expect(errors, hasLength(1), reason: '只有最初那个环报一次错');
      expect(delivered, 200);
    });

    test('异步总线：回调里再 fire 的正常连锁照常送达，on<dynamic> 拿到的是事件本身', () async {
      final bus = FlEventBus();
      addTearDown(bus.destroy);
      final all = <Object?>[];
      final s1 = bus.on<_Ping>().listen((_) => bus.fire(_Pong()));
      final s2 = bus.on<dynamic>().listen(all.add);
      addTearDown(s1.cancel);
      addTearDown(s2.cancel);

      bus.fire(_Ping());
      await Future<void>.delayed(Duration.zero);

      expect(all, hasLength(2));
      expect(all[0], isA<_Ping>());
      // 第 1 层的事件在内部是包装过的，交给订阅者之前必须解包。
      expect(all[1], isA<_Pong>());
    });

    test('customController：绕过 fire 直接 add 的事件照常送达', () async {
      final controller = StreamController<dynamic>.broadcast();
      // 交给总线之后由 bus.destroy() 关闭；重复 close 是安全的。
      addTearDown(() => controller.close());
      final bus = FlEventBus.customController(controller);
      addTearDown(bus.destroy);
      final received = <_Ping>[];
      final sub = bus.on<_Ping>().listen(received.add);
      addTearDown(sub.cancel);

      controller.add(_Ping());
      await Future<void>.delayed(Duration.zero);

      expect(received, hasLength(1));
    });

    test('customController 传入非广播 controller：构造时就抛 ArgumentError', () {
      final controller = StreamController<dynamic>();
      // 单订阅 controller 没有监听者时，close() 返回的 future 不会完成，不能 await。
      addTearDown(() => unawaited(controller.close()));

      expect(
        () => FlEventBus.customController(controller),
        throwsArgumentError,
      );
    });

    test('customController 传入广播 controller：多个订阅者都能收到', () async {
      // controller 交给总线持有，由 bus.destroy() 关闭。
      final bus = FlEventBus.customController(
        StreamController<dynamic>.broadcast(),
      );
      addTearDown(bus.destroy);
      final a = <_Ping>[];
      final b = <_Ping>[];
      final s1 = bus.on<_Ping>().listen(a.add);
      final s2 = bus.on<_Ping>().listen(b.add);
      addTearDown(s1.cancel);
      addTearDown(s2.cancel);

      bus.fire(_Ping());
      await Future<void>.delayed(Duration.zero);

      expect(a, hasLength(1));
      expect(b, hasLength(1));
    });
  });

  group('FlGlobalEventBus', () {
    test('按运行时类型投递：父类型订阅收到子类型，泛型参数不参与路由', () async {
      FlGlobalEventBus.configure(FlEventBus());
      final objects = <Object>[];
      final ints = <int>[];
      final s1 = FlGlobalEventBus.observeEvent<Object>().listen(objects.add);
      final s2 = FlGlobalEventBus.observeEvent<int>().listen(ints.add);
      addTearDown(s1.cancel);
      addTearDown(s2.cancel);

      FlGlobalEventBus.dispatchEvent<num>(1);
      FlGlobalEventBus.dispatchEvent(_Ping());
      await Future<void>.delayed(Duration.zero);

      expect(ints, <int>[1]);
      expect(objects, hasLength(2));
    });
  });
}

class _Ping {}

class _Pong {}

class _LateSubscriber extends StatefulWidget {
  const _LateSubscriber();

  @override
  State<_LateSubscriber> createState() => _LateSubscriberState();
}

class _LateSubscriberState extends State<_LateSubscriber>
    with FlStateEventBusMixin<_LateSubscriber> {
  int received = 0;

  void subscribeLater() => observeEvent<_Ping>(_onPing);

  void _onPing(_Ping event) => received++;

  @override
  Widget build(BuildContext context) => const SizedBox.shrink();
}
