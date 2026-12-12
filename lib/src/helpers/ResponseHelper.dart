import 'dart:io';

import 'package:Q/Q.dart';

class ResponseHelper {
  /// 写入跨域响应头。
  ///
  /// 规则统一由 `CorsConfigure` 决定（与 `CorsInterceptor` 保持一致），
  /// 请求进入时拦截器已经写过一次，这里保留方法用于兼容旧调用。
  static void addCorsHeaders(HttpRequest request, HttpResponse response) {
    if (response == null) return;
    ApplicationContext applicationContext = Application.getApplicationContext();
    HttpRequestConfigure requestConfigure = applicationContext?.configuration?.httpRequestConfigure;
    CorsConfigure cors = requestConfigure == null ? CorsConfigure() : CorsConfigure.from(requestConfigure);
    String origin = request == null || request.headers == null ? null : request.headers.value(CorsHeaders.ORIGIN);
    cors.responseHeaders(origin).forEach((String name, String value) {
      response.headers.set(name, value);
    });
  }
}