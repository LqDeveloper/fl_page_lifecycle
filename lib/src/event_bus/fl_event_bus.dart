import 'dart:async';
import 'dart:collection';

import 'fl_i_event_bus.dart';

/// [FlIEventBus] 的默认实现：单条 `broadcast` 流承载所有事件类型，
/// [on] 按运行时类型过滤。
///
/// 事件类型就是 Dart 类型本身，因此不需要注册表也不会有字符串 key 拼错的问题。
/// 代价是每个 [on] 调用都会派生一条按类型过滤的流——订阅数很大时留意。
///
/// 通常通过 [FlGlobalEventBus] 使用，不必自己 new；需要一条互不干扰的独立总线
/// （例如模块内部通信、或测试里隔离事件）时才直接构造。
class FlEventBus implements FlIEventBus {
  final StreamController<dynamic> _streamController;

  /// 是否正处在一次 [fire] 的派发过程中，见 [fire]。
  bool _dispatching = false;

  /// 派发过程中又被 [fire] 的事件（已按层数包装好），等当前这一个派发完再
  /// 依次发出。只有同步总线会用到。
  final Queue<dynamic> _queued = Queue<dynamic>();

  /// 此刻正把第几层的事件交给订阅者；不在交付过程中为 -1。
  ///
  /// 外部直接 fire 的事件是第 0 层，它的订阅者回调里 fire 的是第 1 层，以此
  /// 类推。[on] 在调用订阅者回调的前后设置和恢复它，于是回调里的 [fire] 能知道
  /// 自己处在连锁的第几层——同步、异步总线都一样，见 [_maxChainDepth]。
  int _deliveringDepth = -1;

  /// 回调里再 fire 的连锁最多允许多少层，见 [fire]。
  ///
  /// 正常的连锁（A 触发 B、B 触发 C）很少超过个位数；超过这个层数基本可以断定
  /// 是 A、B 互相触发的环。只限层数、不限个数：一个回调里连发上千个事件都在
  /// 第 1 层，不受影响。
  static const int _maxChainDepth = 64;

  /// 新建一条独立的事件总线。
  ///
  /// [sync] 为 true 时 [fire] 会**同步**派发给订阅者（`StreamController.broadcast`
  /// 的 `sync` 参数）。默认 false，即事件经微任务异步派发——这是更安全的默认值，
  /// 同步派发会在 `fire` 的调用栈里重入订阅者代码。测试中想省掉
  /// `await pumpEventQueue()` 时可以传 true。
  ///
  /// 同步模式下，订阅者在回调里再 [fire] 是允许的：新事件会排到当前事件派发
  /// 给**所有**订阅者之后再发出（底层的同步广播流本身不允许在派发中途再派发）。
  ///
  /// 两种模式下，订阅者之间互相触发形成的环都会在 64 层处被截断，见 [fire]。
  FlEventBus({bool sync = false})
    : _streamController = StreamController<dynamic>.broadcast(sync: sync);

  /// 用外部提供的 [controller] 建总线，由调用方负责它的关闭。
  ///
  /// 只在确实需要自带 controller 时用（例如要挂 `onListen` / `onCancel` 钩子）；
  /// 只想要同步派发的话用 `FlEventBus(sync: true)` 更省事。
  ///
  /// ## [controller] 必须是广播 controller
  ///
  /// 总线要同时承载多个订阅者。传入单订阅的 controller 时，第二个订阅会抛
  /// `Stream has already been listened to`，所以这里在构造时就检查，不是广播
  /// 流直接抛 [ArgumentError]。
  ///
  /// ## [controller] 必须是 `StreamController<dynamic>`，且编译器帮不了你
  ///
  /// 本总线用**单条流承载所有事件类型**，元素类型一收窄就装不下别的事件。但
  /// Dart 的泛型是协变的——`StreamController<String>` 本身就是
  /// `StreamController<dynamic>` 的子类型，所以传一个收窄的 controller
  /// **照样能通过编译**，把参数类型写成 `StreamController<dynamic>` 也拦不住。
  ///
  /// 也没有可靠的运行时判据：`is StreamController<dynamic>`、
  /// `controller.add is void Function(dynamic)`、
  /// `controller.stream is Stream<Object?>` 对收窄的 controller 全都返回 true
  /// （协变对 `is` 判断和方法 tearoff 同样生效）。
  ///
  /// 因此这里只能靠约定。传错的表现是：[fire] 一个与元素类型不匹配的事件时抛
  /// `TypeError`（`fire` 不会吞掉它），而不是在构造这一刻报错。
  ///
  /// ## 不要直接订阅 [controller] 的流
  ///
  /// 订阅者回调里再 [fire] 的事件，会连同它在连锁里的层数一起包进一个内部对象
  /// 再放进 [controller]（见 [fire] 的「互相触发的环」）。直接听
  /// `controller.stream` 会拿到这个包装对象而不是事件本身；请一律用 [on]，
  /// 它会解包。绕过 [fire] 直接往 [controller] 里 `add` 的事件照常送达，
  /// 按第 0 层处理。
  FlEventBus.customController(StreamController<dynamic> controller)
    : _streamController = _requireBroadcast(controller);

  static StreamController<dynamic> _requireBroadcast(
    StreamController<dynamic> controller,
  ) {
    if (!controller.stream.isBroadcast) {
      throw ArgumentError.value(
        controller,
        'controller',
        '必须是广播 controller（StreamController.broadcast），'
            '否则第二个订阅会抛 "Stream has already been listened to"',
      );
    }
    return controller;
  }

  /// 订阅 [T] 类型的事件：[T] 及其子类型的事件都会收到，`on<dynamic>()` 收到全部。
  ///
  /// 返回广播流。除了按类型过滤，这里还负责在调用订阅者回调的那一小段里记下
  /// 「正在交付第几层的事件」，[fire] 靠它识别互相触发的环。
  @override
  Stream<T> on<T>() => _streamController.stream.transform(
    StreamTransformer<dynamic, T>.fromHandlers(
      handleData: (dynamic raw, EventSink<T> sink) {
        final dynamic event;
        final int depth;
        if (raw is _ChainedEvent) {
          event = raw.event;
          depth = raw.depth;
        } else {
          // 第 0 层的事件不包装，直接是事件本身。
          event = raw;
          depth = 0;
        }
        if (event is! T) {
          return;
        }
        final previous = _deliveringDepth;
        _deliveringDepth = depth;
        try {
          // 订阅未暂停时，回调就在这一行里同步执行。
          sink.add(event);
        } finally {
          _deliveringDepth = previous;
        }
      },
    ),
  );

  /// 发布一个事件，按运行时类型投递给 [on] 的订阅者。总线已关闭时什么也不做。
  ///
  /// 同步总线上，派发过程中再次调用（订阅者在回调里又 fire 了一个事件）时，
  /// 新事件排队，等当前事件派发给所有订阅者之后再依次发出。底层的同步广播流
  /// 不允许在派发中途再派发，直接 `add` 会抛
  /// `Cannot fire new event. Controller is already firing an event`，事件丢失。
  /// 异步总线的 `add` 不会重入，不需要排队。
  ///
  /// ## 互相触发的环会被截断
  ///
  /// A 的回调发 B、B 的回调又发 A，会无限循环下去，卡死当前 isolate——**同步、
  /// 异步总线都会**：同步总线是排队的事件永远发不完；异步总线每一轮都经过
  /// 微任务，不会爆栈，但微任务队列清不空就回不到事件循环，帧回调、定时器、
  /// 手势都得不到执行。
  ///
  /// 所以每个事件都记着自己在连锁里的层数，超过 64 层时这次 [fire] 抛
  /// [StateError]：事件不发出，环就此断开。异常从发起 fire 的那个回调里抛出，
  /// 按订阅回调的惯例交给所在 Zone 的未捕获错误处理（Flutter 里会出现在错误
  /// 日志中），堆栈指向造成环的代码；其他订阅者和已经排队的事件不受影响。
  /// debug 和 release 行为相同。
  ///
  /// 层数只在订阅者回调**同步执行的那一段**里有效：回调里 `await` 之后再 fire，
  /// 算作一次新的第 0 层事件——那样的环每一轮都回过事件循环，不会卡死界面。
  @override
  void fire(dynamic event) {
    if (_streamController.isClosed) {
      return;
    }
    final depth = _deliveringDepth + 1;
    if (depth > _maxChainDepth) {
      throw StateError(
        'FlEventBus: 订阅者回调里再 fire 的连锁超过了 $_maxChainDepth 层，'
        '最后一个事件是 ${event.runtimeType}。这几乎一定是订阅者之间互相触发'
        '的环（A 的回调发 B，B 的回调又发 A）。这个事件已被丢弃，环在这里断开。',
      );
    }
    // 第 0 层是绝大多数事件，不包装，省掉一次分配。
    final dynamic payload = depth == 0 ? event : _ChainedEvent(event, depth);
    if (_dispatching) {
      _queued.add(payload);
      return;
    }
    _dispatching = true;
    try {
      _streamController.add(payload);
      while (_queued.isNotEmpty && !_streamController.isClosed) {
        _streamController.add(_queued.removeFirst());
      }
    } finally {
      _dispatching = false;
      // 总线在派发途中被关闭时，排队的事件也就没有去处了。
      _queued.clear();
    }
  }

  @override
  Future<void> destroy() async {
    await _streamController.close();
  }
}

/// 订阅者回调里 fire 出来的事件，连同它在连锁里的层数。只在总线内部流转，
/// [FlEventBus.on] 交给订阅者之前会解包。
class _ChainedEvent {
  const _ChainedEvent(this.event, this.depth);

  final dynamic event;
  final int depth;
}
