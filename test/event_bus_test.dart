import 'package:Q/src/event/ApplicationEvent.dart';
import 'package:Q/src/event/EventBus.dart';
import 'package:test/test.dart';

/// 事件总线单元测试：分发、匹配、异常隔离、取消订阅。
class PingEvent extends ApplicationEvent {
  final String message;

  PingEvent(this.message, {dynamic source}) : super(source: source);
}

class PongEvent extends ApplicationEvent {
  PongEvent({dynamic source}) : super(source: source);
}

void main() {
  group('订阅与分发', () {
    test('按事件类型精确分发', () {
      EventBus bus = EventBus();
      List<String> received = <String>[];
      bus.subscribe(PingEvent, (ApplicationEvent event) {
        received.add((event as PingEvent).message);
      });
      bus.subscribe(PongEvent, (ApplicationEvent event) {
        received.add('pong');
      });

      int count = bus.publish(PingEvent('hello'));
      expect(count, 1);
      expect(received, <String>['hello']);
    });

    test('监听 ApplicationEvent 能收到所有事件', () {
      EventBus bus = EventBus();
      int total = 0;
      bus.subscribe(ApplicationEvent, (ApplicationEvent event) {
        total++;
      });
      bus.publish(PingEvent('a'));
      bus.publish(PongEvent());
      expect(total, 2);
    });

    test('subscribeOnce 只触发一次', () {
      EventBus bus = EventBus();
      int count = 0;
      bus.subscribeOnce(PingEvent, (ApplicationEvent event) {
        count++;
      });
      bus.publish(PingEvent('a'));
      bus.publish(PingEvent('b'));
      expect(count, 1);
    });

    test('取消订阅后不再收到事件', () {
      EventBus bus = EventBus();
      int count = 0;
      EventSubscription subscription = bus.subscribe(PingEvent, (ApplicationEvent event) {
        count++;
      });
      bus.publish(PingEvent('a'));
      subscription.cancel();
      bus.publish(PingEvent('b'));
      expect(count, 1);
      expect(subscription, isNotNull);
    });

    test('重复取消订阅不报错', () {
      EventBus bus = EventBus();
      EventSubscription subscription = bus.subscribe(PingEvent, (ApplicationEvent event) {});
      subscription.cancel();
      subscription.cancel();
    });

    test('hasListeners / listenerCount 反映订阅状态', () {
      EventBus bus = EventBus();
      expect(bus.hasListeners(PingEvent), isFalse);
      bus.subscribe(PingEvent, (ApplicationEvent event) {});
      bus.subscribe(PingEvent, (ApplicationEvent event) {});
      expect(bus.hasListeners(PingEvent), isTrue);
      expect(bus.listenerCount, 2);
    });
  });

  group('异常隔离', () {
    test('一个监听器抛错不影响其它监听器，并聚合抛错', () {
      EventBus bus = EventBus();
      List<String> order = <String>[];
      bus.subscribe(PingEvent, (ApplicationEvent event) {
        order.add('first');
        throw StateError('boom');
      });
      bus.subscribe(PingEvent, (ApplicationEvent event) {
        order.add('second');
      });

      expect(() => bus.publish(PingEvent('a')), throwsA(isA<EventDispatchException>()));
      expect(order, <String>['first', 'second']);
    });

    test('publishQuietly 吞掉监听器异常', () {
      EventBus bus = EventBus();
      List<EventDispatchError> errors = <EventDispatchError>[];
      bus.subscribe(PingEvent, (ApplicationEvent event) {
        throw StateError('boom');
      });
      int handled = bus.publishQuietly(PingEvent('a'), onError: errors.add);
      expect(handled, 1);
      expect(errors.length, 1);
      expect(errors.single.cause, isA<StateError>());
    });
  });

  group('关闭', () {
    test('关闭后发布返回 0 且清空监听器', () {
      EventBus bus = EventBus();
      int count = 0;
      bus.subscribe(PingEvent, (ApplicationEvent event) {
        count++;
      });
      bus.close();
      expect(bus.listenerCount, 0);
      expect(bus.publish(PingEvent('a')), 0);
      expect(count, 0);
    });

    test('关闭后再订阅抛 StateError', () {
      EventBus bus = EventBus();
      bus.close();
      expect(() => bus.subscribe(PingEvent, (ApplicationEvent event) {}), throwsA(isA<StateError>()));
    });
  });
}