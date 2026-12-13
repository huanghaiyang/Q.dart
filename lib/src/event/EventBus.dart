import 'package:Q/src/event/ApplicationEvent.dart';

/// 监听器统一签名
typedef EventListener = void Function(ApplicationEvent event);

/// 一次订阅的句柄，用于取消订阅
class EventSubscription {
  final EventBus _bus;
  final Type _eventType;
  final EventListener _listener;

  EventSubscription(this._bus, this._eventType, this._listener);

  /// 取消订阅（重复调用安全）
  void cancel() {
    _bus._unsubscribe(_eventType, _listener);
  }
}

/// 同步事件总线。
///
/// 取舍：
/// * **同步**分发。异步分发会让「发布 → 断言副作用」变成竞态，
///   测试和启动流程都会变脆；需要异步的地方由监听器自己开 microtask。
/// * **异常隔离**。一个监听器抛错不能阻断其它监听器；默认收集错误并
///   在分发结束后抛出 [EventDispatchException]，也可配置为仅记录。
/// * 按**运行时类型**匹配：监听 `ApplicationEvent` 能收到全部事件。
class EventBus {
  final Map<Type, List<EventListener>> _listeners = <Type, List<EventListener>>{};
  final List<EventDispatchError> _errors = <EventDispatchError>[];
  bool _dispatching = false;
  bool _closed = false;

  /// 监听器自身抛错时是否继续分发并聚合抛错
  final bool failFast;

  EventBus({this.failFast = false});

  /// 是否正在分发（用于阻止在监听器里递归改订阅导致并发修改）
  bool get isDispatching => _dispatching;

  /// 已注册监听器数量
  int get listenerCount {
    int total = 0;
    _listeners.forEach((Type type, List<EventListener> list) {
      total += list.length;
    });
    return total;
  }

  /// 订阅；[eventType] 为 null 时按 [ApplicationEvent] 处理
  EventSubscription subscribe(Type eventType, EventListener listener) {
    if (listener == null) {
      throw ArgumentError('listener 不能为空');
    }
    if (_closed) {
      throw StateError('事件总线已关闭，不能再订阅');
    }
    Type key = eventType ?? ApplicationEvent;
    List<EventListener> list = _listeners[key];
    if (list == null) {
      list = <EventListener>[];
      _listeners[key] = list;
    }
    list.add(listener);
    return EventSubscription(this, key, listener);
  }

  /// 只订阅一次：触发后自动取消
  EventSubscription subscribeOnce(Type eventType, EventListener listener) {
    EventListener wrapper;
    wrapper = (ApplicationEvent event) {
      _unsubscribe(eventType ?? ApplicationEvent, wrapper);
      listener(event);
    };
    return subscribe(eventType, wrapper);
  }

  /// 是否有某类型的监听器
  bool hasListeners(Type eventType) {
    if (eventType == null) {
      return false;
    }
    List<EventListener> list = _listeners[eventType];
    return list != null && list.isNotEmpty;
  }

  /// 发布事件，返回被调用的监听器数量
  int publish(ApplicationEvent event) {
    if (event == null) {
      throw ArgumentError('event 不能为空');
    }
    if (_closed) {
      // 关闭后仍允许发布？不允许——否则监听器可能访问已释放资源
      return 0;
    }

    List<EventListener> targets = <EventListener>[];
    _listeners.forEach((Type type, List<EventListener> list) {
      if (_matches(event, type)) {
        targets.addAll(List<EventListener>.from(list));
      }
    });

    bool previous = _dispatching;
    _dispatching = true;
    _errors.clear();
    try {
      for (EventListener listener in targets) {
        try {
          listener(event);
        } catch (e, stack) {
          _errors.add(EventDispatchError(event, listener, e, stack));
          if (failFast) {
            throw EventDispatchException(_errors);
          }
        }
      }
    } finally {
      _dispatching = previous;
    }

    if (_errors.isNotEmpty) {
      throw EventDispatchException(_errors);
    }
    return targets.length;
  }

  /// 发布并吞掉监听器异常（只记录），适合关闭流程等不能失败的位置
  int publishQuietly(ApplicationEvent event, {void Function(EventDispatchError error) onError}) {
    try {
      return publish(event);
    } on EventDispatchException catch (e) {
      for (EventDispatchError error in e.errors) {
        if (onError != null) {
          onError(error);
        } else {
          print('事件 ${error.event} 的监听器执行失败：${error.cause}');
        }
      }
      return e.errors.length;
    }
  }

  /// 清空所有订阅
  void clear() {
    _listeners.clear();
  }

  /// 关闭：清空订阅并拒绝后续发布
  void close() {
    _listeners.clear();
    _closed = true;
  }

  bool _matches(ApplicationEvent event, Type listenerType) {
    if (listenerType == ApplicationEvent) {
      return true;
    }
    return event.runtimeType == listenerType;
  }

  void _unsubscribe(Type eventType, EventListener listener) {
    List<EventListener> list = _listeners[eventType];
    if (list == null) {
      return;
    }
    list.remove(listener);
    if (list.isEmpty) {
      _listeners.remove(eventType);
    }
  }
}

/// 单个监听器失败记录
class EventDispatchError {
  final ApplicationEvent event;
  final EventListener listener;
  final dynamic cause;
  final StackTrace stackTrace;

  EventDispatchError(this.event, this.listener, this.cause, this.stackTrace);

  @override
  String toString() {
    return 'EventDispatchError(event=${event.runtimeType}, cause=$cause)';
  }
}

/// 分发过程中收集到的监听器异常
class EventDispatchException implements Exception {
  final List<EventDispatchError> errors;

  EventDispatchException(this.errors);

  @override
  String toString() {
    List<String> lines = errors
        .map((EventDispatchError error) => '  - ${error.event.runtimeType}: ${error.cause}')
        .toList();
    return 'EventDispatchException(${errors.length} 个监听器执行失败)\n${lines.join("\n")}';
  }
}