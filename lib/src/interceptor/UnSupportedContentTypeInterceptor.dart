import 'dart:io';

import 'package:Q/src/aware/InterceptorContext.dart';
import 'package:Q/src/helpers/UnSupportedContentTypeHelper.dart';
import 'package:Q/src/interceptor/AbstractInterceptor.dart';
import 'package:Q/src/views/UnSupportedContentTypeView.dart';

class UnSupportedContentTypeInterceptor implements AbstractInterceptor {
  UnSupportedContentTypeInterceptor._();

  static UnSupportedContentTypeInterceptor _instance;

  static UnSupportedContentTypeInterceptor instance() {
    return _instance ?? (_instance = UnSupportedContentTypeInterceptor._());
  }

  @override
  Future<bool> preHandle(HttpRequest req, HttpResponse res, InterceptorContext interceptorContext) async {
    bool passed = await UnSupportedContentTypeHelper.checkSupported(req);
    if (!passed) {
      // 由拦截器链统一收尾：这里只写状态码与内容并返回 false，
      // 不要再先写响应体再抛异常，否则 415 会被后续默认错误处理覆盖成 500。
      String mimeType = req.headers.contentType == null ? 'unknown' : req.headers.contentType.mimeType;
      res.statusCode = HttpStatus.unsupportedMediaType;
      res.headers.contentType = ContentType.text;
      res.write(UnSupportedContentTypeView().toRaw(req, res, extra: {'unSupported': mimeType}));
      return false;
    }
    return passed;
  }

  @override
  void postHandle(HttpRequest req, HttpResponse res, InterceptorContext interceptorContext) {}
}
