import 'dart:io';

import 'package:Q/Q.dart';
import 'package:Q/src/aware/InterceptorContext.dart';
import 'package:Q/src/interceptor/AbstractInterceptor.dart';
import 'package:Q/src/interceptor/CorsInterceptor.dart';

/// 预检请求应答拦截器。
///
/// `CorsInterceptor` 已经负责「带 `Access-Control-Request-Method` 的 OPTIONS」
/// 的完整预检应答（`204` + `Access-Control-Allow-*` + `Max-Age`），
/// 这里只兜住剩下的情况：**不带该头的裸 `OPTIONS`**。
///
/// 两者共用 `CorsConfigure`，状态码统一为 `204`，避免出现
/// 「一处回 200 空体、一处回 204」的不一致，也不会写出两套互相覆盖的头。
class HttpPrefetchInterceptor implements AbstractInterceptor {
  HttpPrefetchInterceptor._();

  static HttpPrefetchInterceptor _instance;

  static HttpPrefetchInterceptor instance() {
    return _instance ?? (_instance = HttpPrefetchInterceptor._());
  }

  @override
  Future<bool> preHandle(HttpRequest req, HttpResponse res, InterceptorContext interceptorContext) async {
    if (req.method.toUpperCase() != 'OPTIONS') return true;
    // 真正的跨域预检已由 CorsInterceptor 处理并短路，走到这里说明是裸 OPTIONS
    if (CorsInterceptor.isPreflight(req)) return true;

    ApplicationContext applicationContext = Application.getApplicationContext();
    HttpRequestConfigure requestConfigure = applicationContext?.configuration?.httpRequestConfigure;
    if (requestConfigure != null && requestConfigure.prefetchStrategy == PrefetchStrategy.NOT_ALLOW) {
      return true;
    }

    CorsConfigure cors = requestConfigure == null ? CorsConfigure() : CorsConfigure.from(requestConfigure);
    String origin = req.headers.value(CorsHeaders.ORIGIN);
    Map<String, String> headers = cors.responseHeaders(origin);
    if (headers != null) {
      headers.forEach((String name, String value) {
        res.headers.set(name, value);
      });
    }
    res.statusCode = HttpStatus.noContent;
    return false;
  }

  @override
  void postHandle(HttpRequest req, HttpResponse res, InterceptorContext interceptorContext) {}
}