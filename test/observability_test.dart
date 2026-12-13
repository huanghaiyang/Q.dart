import 'package:Q/src/observability/MetricsCollector.dart';
import 'package:Q/src/observability/ObservabilityHandler.dart';
import 'package:test/test.dart';

void main() {
  group('MetricsCollector', () {
    setUp(() => MetricsCollector.instance.reset());

    test('统计总数、在途、状态码分桶与延迟', () {
      MetricsCollector metrics = MetricsCollector.instance;
      metrics.begin();
      metrics.begin();
      expect(metrics.activeRequests, 2);
      expect(metrics.totalRequests, 2);

      metrics.end(200, Duration(milliseconds: 10));
      metrics.end(404, Duration(milliseconds: 30));

      Map<String, dynamic> snapshot = metrics.snapshot();
      expect(snapshot['requests']['active'], 0);
      expect(snapshot['requests']['total'], 2);
      expect(snapshot['requests']['clientErrors'], 1);
      expect(snapshot['requests']['serverErrors'], 0);
      expect(snapshot['requests']['byStatusClass']['2xx'], 1);
      expect(snapshot['requests']['byStatusClass']['4xx'], 1);
      expect(snapshot['latencyMicros']['average'], 20000);
      expect(snapshot['latencyMicros']['max'], 30000);
    });

    test('5xx 计入 serverErrors', () {
      MetricsCollector metrics = MetricsCollector.instance;
      metrics.begin();
      metrics.end(503, Duration(milliseconds: 1));
      expect(metrics.snapshot()['requests']['serverErrors'], 1);
      expect(metrics.snapshot()['requests']['clientErrors'], 0);
    });

    test('在途计数不会减到负数', () {
      MetricsCollector metrics = MetricsCollector.instance;
      metrics.end(200, Duration(milliseconds: 1));
      expect(metrics.activeRequests, 0);
    });

    test('topPaths 按次数降序且受上限约束', () {
      MetricsCollector metrics = MetricsCollector.instance;
      [1, 2, 3].forEach((_) => metrics.recordPath('/a'));
      [1, 2].forEach((_) => metrics.recordPath('/b'));
      metrics.recordPath('/c');
      Map<String, int> top = metrics.snapshot(topPaths: 2)['topPaths'];
      expect(top.keys.toList(), ['/a', '/b']);
      expect(top['/a'], 3);
    });

    test('reset 清空所有计数', () {
      MetricsCollector metrics = MetricsCollector.instance;
      metrics.begin();
      metrics.end(500, Duration(milliseconds: 5));
      metrics.reset();
      Map<String, dynamic> snapshot = metrics.snapshot();
      expect(snapshot['requests']['total'], 0);
      expect(snapshot['requests']['serverErrors'], 0);
      expect(snapshot['latencyMicros']['max'], 0);
      expect(metrics.startedAt, isNull);
    });

    test('路径基数有上限：动态路径不会无限增长', () {
      MetricsCollector metrics = MetricsCollector.withLimit(3);
      for (int i = 0; i < 100; i++) {
        metrics.recordPath('/users/$i');
      }
      expect(metrics.trackedPathCount, lessThanOrEqualTo(4)); // 3 个真实路径 + 归并桶
      expect(metrics.trackedPathCount, lessThan(100));
      expect(metrics.overflowPathCount, greaterThan(0));
      Map<String, int> top = metrics.snapshot(topPaths: 10)['topPaths'];
      expect(top.containsKey(MetricsCollector.otherPathsBucket), isTrue);
      expect(top[MetricsCollector.otherPathsBucket], metrics.overflowPathCount);
    });

    test('已跟踪路径继续累加，不占新名额', () {
      MetricsCollector metrics = MetricsCollector.withLimit(2);
      metrics.recordPath('/a');
      metrics.recordPath('/b');
      for (int i = 0; i < 5; i++) {
        metrics.recordPath('/a');
      }
      expect(metrics.overflowPathCount, 0);
      expect(metrics.snapshot()['topPaths']['/a'], 6);
      metrics.recordPath('/c');
      expect(metrics.overflowPathCount, 1);
    });

    test('snapshot 暴露基数信息', () {
      MetricsCollector metrics = MetricsCollector.withLimit(5);
      metrics.recordPath('/a');
      Map<String, dynamic> info = metrics.snapshot()['pathCardinality'];
      expect(info['tracked'], 1);
      expect(info['limit'], 5);
      expect(info['overflowed'], 0);
    });
  });

  group('ObservabilityHandler', () {
    setUp(() {
      MetricsCollector.instance.reset();
      ObservabilityHandler.reset();
    });

    test('无探针时状态为 UP', () async {
      ObservabilityHandler handler = ObservabilityHandler.instance();
      Map<String, dynamic> payload = await handler.healthPayload();
      expect(payload['status'], 'UP');
      expect(payload['checks'], isNull);
      expect(payload['totalRequests'], 0);
    });

    test('探针失败时状态为 DOWN 并标注具体探针', () async {
      ObservabilityHandler handler = ObservabilityHandler.instance(checks: {
        'db': () async => true,
        'mq': () async => false,
        'boom': () async => throw StateError('boom'),
      });
      Map<String, dynamic> payload = await handler.healthPayload();
      expect(payload['status'], 'DOWN');
      expect(payload['checks']['db'], 'UP');
      expect(payload['checks']['mq'], 'DOWN');
      // 探针抛异常不应把健康检查打挂
      expect(payload['checks']['boom'], 'DOWN');
    });
  });
}