import 'dart:convert';
import 'dart:io';

import 'package:Q/src/Application.dart';
import 'package:Q/src/Context.dart';
import 'package:Q/src/observability/MetricsCollector.dart';
import 'package:Q/src/security/SecurityUtils.dart';

/// 内置健康检查与指标路由
///
/// ```dart
/// app.enableObservability();                  // GET /health, GET /metrics
/// app.enableObservability(
///   healthPath: '/actuator/health',
///   metricsPath: '/actuator/metrics',
///   exposeMetrics: false,                     // 只留健康检查
///   checks: {'database': () async => true},   // 业务自定义探针
///   accessToken: Platform.environment['OPS_TOKEN'], // 需要鉴权时
/// );
/// ```
///
/// 指标与探针会暴露请求量、错误率、依赖健康状态，生产环境务必设置
/// `accessToken`（或把这些路径交给鉴权中间件），不要让它们裸奔在公网。
class ObservabilityHandler {
  final String healthPath;
  final String metricsPath;
  final bool exposeMetrics;
  final Map<String, Future<bool> Function()> checks;

  /// 非空时，请求必须携带 `Authorization: Bearer <token>`
  /// 或 `X-Observability-Token: <token>`
  final String accessToken;

  ObservabilityHandler._({
    this.healthPath = '/health',
    this.metricsPath = '/metrics',
    this.exposeMetrics = true,
    this.checks = const <String, Future<bool> Function()>{},
    this.accessToken,
  });

  static ObservabilityHandler _instance;

  static ObservabilityHandler instance({
    String healthPath = '/health',
    String metricsPath = '/metrics',
    bool exposeMetrics = true,
    Map<String, Future<bool> Function()> checks = const <String, Future<bool> Function()>{},
    String accessToken,
  }) {
    return _instance ?? (_instance = ObservabilityHandler._(
      healthPath: healthPath,
      metricsPath: metricsPath,
      exposeMetrics: exposeMetrics,
      checks: checks,
      accessToken: accessToken,
    ));
  }

  static void reset() => _instance = null;

  /// 注册到应用
  void register(Application application) {
    if (application == null) {
      return;
    }
    application.get(healthPath, (Context context, [dynamic req, dynamic res]) async {
      Map<String, dynamic> denied = _guard(context);
      if (denied != null) {
        return denied;
      }
      return await healthPayload();
    });
    if (exposeMetrics) {
      application.get(metricsPath, (Context context, [dynamic req, dynamic res]) async {
        Map<String, dynamic> denied = _guard(context);
        if (denied != null) {
          return denied;
        }
        return MetricsCollector.instance.snapshot();
      });
    }
  }

  /// 鉴权：返回 null 表示放行，否则返回 401 载荷
  Map<String, dynamic> _guard(Context context) {
    if (accessToken == null || accessToken.isEmpty) {
      return null;
    }
    HttpRequest request = context.request == null ? null : context.request.req;
    if (request == null) {
      return _unauthorized(context);
    }
    String provided = request.headers.value(HttpHeaders.authorizationHeader);
    if (provided != null && provided.toLowerCase().startsWith('bearer ')) {
      provided = provided.substring(7).trim();
    } else {
      provided = request.headers.value('X-Observability-Token');
    }
    if (provided == null || !SecurityUtils.secureCompare(provided, accessToken)) {
      return _unauthorized(context);
    }
    return null;
  }

  Map<String, dynamic> _unauthorized(Context context) {
    if (context != null && context.response != null) {
      context.response.statusCode = HttpStatus.unauthorized;
    }
    return <String, dynamic>{'status': HttpStatus.unauthorized, 'error': 'Unauthorized'};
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