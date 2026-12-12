import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:Q/src/Context.dart';
import 'package:Q/src/Middleware.dart';

/// 速率限制中间件（BEFORE）。
///
/// 超出配额时直接写出 `429` 并把响应标记为 committed，
/// 服务器随后会跳过路由匹配，不会再执行处理函数。
///
/// ```dart
/// app.use(RateLimitMiddleware(windowSeconds: 60, maxRequests: 100));
/// ```
class RateLimitMiddleware implements Middleware {
  @override
  MiddlewareType type = MiddlewareType.BEFORE;

  @override
  int priority = 100;

  @override
  String name = 'rate_limit';

  @override
  String group = 'security';

  /// 存储客户端的请求次数
  final Map<String, _RateLimitInfo> _rateLimits = {};

  /// 时间窗口（秒）
  final int windowSeconds;

  /// 每个时间窗口内的最大请求数
  final int maxRequests;

  /// 限制策略
  final RateLimitStrategy strategy;

  RateLimitMiddleware({
    this.windowSeconds = 60,
    this.maxRequests = 100,
    this.strategy = RateLimitStrategy.IP,
  });

  @override
  Future<Context> handle(Context context, Function onFinished, Function onError) async {
    String clientId = _getClientId(context);
    _cleanupExpired();

    if (_isRateLimited(clientId)) {
      _writeTooManyRequests(context);
      return context;
    }

    _recordRequest(clientId);
    int count = _rateLimits[clientId]?.count ?? 0;
    int remaining = max(0, maxRequests - count);
    HttpHeaders headers = context.response.headers;
    if (headers != null) {
      headers.set('X-RateLimit-Limit', '$maxRequests');
      headers.set('X-RateLimit-Remaining', '$remaining');
      headers.set('X-RateLimit-Window', '$windowSeconds');
    }

    return await onFinished();
  }

  /// 直接写出 429，并标记 committed 让服务器跳过路由
  void _writeTooManyRequests(Context context) {
    HttpResponse res = context.response.res;
    context.response.status = HttpStatus.tooManyRequests;
    res.statusCode = HttpStatus.tooManyRequests;
    res.headers.contentType = ContentType.json;
    res.headers.set('X-RateLimit-Limit', '$maxRequests');
    res.headers.set('X-RateLimit-Remaining', '0');
    res.headers.set('X-RateLimit-Window', '$windowSeconds');
    res.headers.set('Retry-After', '$windowSeconds');
    res.write(jsonEncode({
      'status': HttpStatus.tooManyRequests,
      'error': 'Too Many Requests',
      'message': 'Rate limit exceeded. Please try again later.',
    }));
    context.response.committed = true;
  }

  String _getClientId(Context context) {
    HttpRequest req = context.request.req;
    String remoteAddress = '-';
    try {
      remoteAddress = req.connectionInfo?.remoteAddress?.address ?? '-';
    } catch (e) {
      remoteAddress = '-';
    }
    switch (strategy) {
      case RateLimitStrategy.IP:
        return remoteAddress;
      case RateLimitStrategy.HEADER:
        return req.headers.value('X-Client-Id') ?? remoteAddress;
      case RateLimitStrategy.TOKEN:
        String token = req.headers.value('Authorization');
        return token?.replaceFirst('Bearer ', '') ?? remoteAddress;
      default:
        return remoteAddress;
    }
  }

  bool _isRateLimited(String clientId) {
    _RateLimitInfo info = _rateLimits[clientId];
    if (info == null) {
      return false;
    }
    if (DateTime.now().difference(info.startTime).inSeconds < windowSeconds) {
      return info.count >= maxRequests;
    }
    return false;
  }

  void _recordRequest(String clientId) {
    _RateLimitInfo info = _rateLimits[clientId];
    if (info == null || DateTime.now().difference(info.startTime).inSeconds >= windowSeconds) {
      _rateLimits[clientId] = _RateLimitInfo(DateTime.now(), 1);
    } else {
      info.count++;
    }
  }

  void _cleanupExpired() {
    List<String> expiredKeys = [];
    DateTime now = DateTime.now();
    _rateLimits.forEach((key, info) {
      if (now.difference(info.startTime).inSeconds >= windowSeconds) {
        expiredKeys.add(key);
      }
    });
    for (String key in expiredKeys) {
      _rateLimits.remove(key);
    }
  }
}

/// 速率限制策略
enum RateLimitStrategy {
  IP, // 基于IP地址
  HEADER, // 基于自定义头
  TOKEN, // 基于认证令牌
}

/// 速率限制信息
class _RateLimitInfo {
  final DateTime startTime;
  int count;

  _RateLimitInfo(this.startTime, this.count);
}