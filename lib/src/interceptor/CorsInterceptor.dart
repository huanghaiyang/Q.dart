import 'dart:io';

import 'package:Q/Q.dart';
import 'package:Q/src/aware/InterceptorContext.dart';
import 'package:Q/src/interceptor/AbstractInterceptor.dart';

/// 跨域拦截器。
///
/// 由 `application.configuration.request` 中的
/// `allowedOrigins` / `allowedHeaders` / `allowedMethods` /
/// `allowedCredentials` / `maxAge` 驱动：
/// + 所有请求（含 404 / 405 / 500 / 静态资源）都会先写入跨域响应头；
/// + 预检请求（`OPTIONS` + `Access-Control-Request-Method`）命中时
///   直接返回 `204`，不再进入路由匹配，避免预检落到 404；
/// + 允许携带凭证时回显请求来源并附加 `Vary: Origin`，不回写 `*`；
/// + `prefetchStrategy` 为 `not_allow` 时只写响应头，不自动应答预检。
class CorsInterceptor implements AbstractInterceptor {
  CorsInterceptor._();

  static CorsInterceptor _instance;

  static CorsInterceptor instance() {
    return _instance ?? (_instance = CorsInterceptor._());
  }

  /// 是否为跨域预检请求。
  static bool isPreflight(HttpRequest req) {
    if (req == null) return false;
    if (req.headers == null) return false;
    if (req.method.toUpperCase() != 'OPTIONS') return false;
    return req.headers.value(CorsHeaders.REQUEST_METHOD) != null;
  }

  /// 当前生效的跨域配置；容器尚未初始化时按「放开全部来源」处理。
  CorsConfigure get configure {
    ApplicationContext applicationContext = Application.getApplicationContext();
    HttpRequestConfigure requestConfigure = applicationContext?.configuration?.httpRequestConfigure;
    if (requestConfigure == null) {
      return CorsConfigure();
    }
    return CorsConfigure.from(requestConfigure);
  }

  /// 是否自动应答预检请求。
  bool get autoReply {
    ApplicationContext applicationContext = Application.getApplicationContext();
    HttpRequestConfigure requestConfigure = applicationContext?.configuration?.httpRequestConfigure;
    if (requestConfigure == null) return true;
    return requestConfigure.prefetchStrategy != PrefetchStrategy.NOT_ALLOW;
  }

  @override
  Future<bool> preHandle(HttpRequest req, HttpResponse res, InterceptorContext interceptorContext) async {
    CorsConfigure cors = this.configure;
    String origin = req.headers.value(CorsHeaders.ORIGIN);

    Map<String, String> responseHeaders = cors.responseHeaders(origin);
    _write(res, responseHeaders);

    if (isPreflight(req)) {
      if (responseHeaders.isEmpty) {
        // 来源不被允许：直接拒绝预检，避免浏览器只报跨域失败而看不到原因
        res.statusCode = HttpStatus.forbidden;
        res.write('CORS origin is not allowed.');
        return false;
      }
      if (autoReply) {
        _write(
            res,
            cors.preflightHeaders(
                requestOrigin: origin,
                requestMethod: req.headers.value(CorsHeaders.REQUEST_METHOD),
                requestHeaders: req.headers.value(CorsHeaders.REQUEST_HEADERS)));
        res.statusCode = HttpStatus.noContent;
        return false;
      }
    }
    return true;
  }

  @override
  void postHandle(HttpRequest req, HttpResponse res, InterceptorContext interceptorContext) {}

  void _write(HttpResponse res, Map<String, String> headers) {
    if (res == null || headers == null || headers.isEmpty) return;
    headers.forEach((String name, String value) {
      res.headers.set(name, value);
    });
  }
}