import 'dart:convert';

import 'package:Q/src/Application.dart';
import 'package:Q/src/Context.dart';
import 'package:Q/src/observability/MetricsCollector.dart';

/// 内置健康检查与指标路由
///
/// ```dart
/// app.enableObservability();                  // GET /health, GET /metrics
/// app.enableObservability(
///   healthPath: '/actuator/health',
///   metricsPath: '/actuator/metrics',
///   exposeMetrics: false,                     // 只留健康检查
///   checks: {'database': () async => true},   // 业务自定义探针
/// );
/// ```
class ObservabilityHandler {
  final String healthPath;
  final String metricsPath;
  final bool exposeMetrics;
  final Map<String, Future<bool> Function()> checks;

  ObservabilityHandler._({
    this.healthPath = '/health',
    this.metricsPath = '/metrics',
    this.exposeMetrics = true,
    this.checks = const <String, Future<bool> Function()>{},
  });

  static ObservabilityHandler _instance;

  static ObservabilityHandler instance({
    String healthPath = '/health',
    String metricsPath = '/metrics',
    bool exposeMetrics = true,
    Map<String, Future<bool> Function()> checks = const <String, Future<bool> Function()>{},
  }) {
    return _instance ?? (_instance = ObservabilityHandler._(
      healthPath: healthPath,
      metricsPath: metricsPath,
      exposeMetrics: exposeMetrics,
      checks: checks,
    ));
  }

  static void reset() => _instance = null;

  /// 注册到应用
  void register(Application application) {
    if (application == null) {
      return;
    }
    application.get(healthPath, (Context context, [dynamic req, dynamic res]) async {
      return await healthPayload();
    });
    if (exposeMetrics) {
      application.get(metricsPath, (Context context, [dynamic req, dynamic res]) async {
        return MetricsCollector.instance.snapshot();
      });
    }
  }

  /// 健康检查载荷；任一探针失败时 `status` 为 `DOWN`
  Future<Map<String, dynamic>> healthPayload() async {
    Map<String, dynamic> details = <String, dynamic>{};
    bool healthy = true;
    for (String name in checks.keys) {
      bool ok;
      try {
        ok = await checks[name]();
      } catch (e) {
        ok = false;
      }
      details[name] = ok ? 'UP' : 'DOWN';
      if (!ok) {
        healthy = false;
      }
    }
    MetricsCollector metrics = MetricsCollector.instance;
    return <String, dynamic>{
      'status': healthy ? 'UP' : 'DOWN',
      'uptimeSeconds': metrics.startedAt == null ? 0 : DateTime.now().difference(metrics.startedAt).inSeconds,
      'activeRequests': metrics.activeRequests,
      'totalRequests': metrics.totalRequests,
      if (details.isNotEmpty) 'checks': details,
    };
  }
}