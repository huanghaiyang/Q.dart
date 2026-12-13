import 'dart:convert';
import 'dart:io';

import 'package:Q/src/aware/InterceptorContext.dart';
import 'package:Q/src/interceptor/AbstractInterceptor.dart';
import 'package:Q/src/security/xss/XssFilter.dart';

/// XSS 防护拦截器
///
/// 责任有两块：
/// 1. 检查 query 与请求头里的可疑脚本并（可选）拦截；
/// 2. 写入安全响应头。
///
/// 安全头必须在响应提交前写（`preHandle`）。原实现放在 `postHandle`，
/// 那时路由已经把响应写进 socket，`res.headers.set` 会抛
/// `HttpException: HTTP headers are not mutable`，安全头一个都没生效。
///
/// 注意：请求体不在 `preHandle` 里检查——此时 body 还没被 resolver 读取，
/// 强行在这里读会把流消费掉。请求体过滤交给业务侧或 `XssFilter` 手动调用。
class XssInterceptor implements AbstractInterceptor {
  final bool enabled;
  final bool blockRequest;
  final List<String> protectedContentTypes;
  final Map<String, String> securityHeaders;

  XssInterceptor._({
    this.enabled = true,
    this.blockRequest = true,
    this.protectedContentTypes = const [
      'application/x-www-form-urlencoded',
      'application/json',
      'multipart/form-data',
    ],
    this.securityHeaders = const {
      'X-XSS-Protection': '1; mode=block',
      'X-Content-Type-Options': 'nosniff',
      'X-Frame-Options': 'DENY',
      'Content-Security-Policy': "default-src 'self'",
    },
  });

  static XssInterceptor _instance;

  static XssInterceptor instance({
    bool enabled = true,
    bool blockRequest = true,
    List<String> protectedContentTypes = const [
      'application/x-www-form-urlencoded',
      'application/json',
      'multipart/form-data',
    ],
    Map<String, String> securityHeaders = const {
      'X-XSS-Protection': '1; mode=block',
      'X-Content-Type-Options': 'nosniff',
      'X-Frame-Options': 'DENY',
      'Content-Security-Policy': "default-src 'self'",
    },
  }) {
    return _instance ?? (_instance = XssInterceptor._(
      enabled: enabled,
      blockRequest: blockRequest,
      protectedContentTypes: protectedContentTypes,
      securityHeaders: securityHeaders,
    ));
  }

  /// 测试/重新初始化用：清空单例
  static void reset() => _instance = null;

  @override
  Future<bool> preHandle(HttpRequest req, HttpResponse res, InterceptorContext interceptorContext) async {
    // 安全头先写：此时响应还没提交，可以安全修改
    _applySecurityHeaders(res);

    if (!enabled) {
      return true;
    }

    // 检查 URL 参数
    Map<String, String> queryParams = req.uri.queryParameters;
    for (String key in queryParams.keys) {
      String value = queryParams[key];
      if (value != null && XssFilter.containsXss(value)) {
        if (blockRequest) {
          await _reject(res, 'XSS attack detected in query parameter: $key');
          return false;
        }
      }
    }

    // 检查请求头
    String hitHeader;
    req.headers.forEach((String headerName, List<String> headerValues) {
      if (hitHeader != null || headerValues == null) {
        return;
      }
      for (String value in headerValues) {
        if (value != null && XssFilter.containsXss(value)) {
          hitHeader = headerName;
          return;
        }
      }
    });
    if (hitHeader != null && blockRequest) {
      await _reject(res, 'XSS attack detected in header: $hitHeader');
      return false;
    }

    return true;
  }

  @override
  void postHandle(HttpRequest req, HttpResponse res, InterceptorContext interceptorContext) {
    // 安全头已在 preHandle 写入；响应此时可能已提交，不能再改响应头
  }

  void _applySecurityHeaders(HttpResponse res) {
    if (!enabled || securityHeaders == null) {
      return;
    }
    try {
      securityHeaders.forEach((key, value) {
        res.headers.set(key, value);
      });
    } catch (e) {
      // 响应已提交时忽略，避免把正常请求打挂
    }
  }

  Future<void> _reject(HttpResponse res, String message) async {
    res.statusCode = HttpStatus.badRequest;
    res.headers.contentType = ContentType.json;
    // 用 jsonEncode 序列化：参数名/头名来自请求，直接拼字符串会破坏 JSON
    res.write(jsonEncode({
      'status': HttpStatus.badRequest,
      'error': 'Bad Request',
      'message': message,
    }));
    await res.close();
  }
}