import 'dart:convert';
import 'dart:io';

import 'package:Q/src/aware/InterceptorContext.dart';
import 'package:Q/src/interceptor/AbstractInterceptor.dart';
import 'package:Q/src/security/csrf/CsrfTokenGenerator.dart';

/// CSRF 保护拦截器（双提交 Cookie）
///
/// 规则：
/// 1. 受保护方法必须同时带 `X-CSRF-Token` 请求头和 `csrf_token` Cookie；
/// 2. 请求头里的随机串必须与 Cookie 解码后的随机串一致（恒定时间比较）；
/// 3. Cookie 内嵌签发时间，超过 `tokenMaxAge`（毫秒）即视为过期；
/// 4. 只有客户端还没有令牌时才下发新 Cookie，不在每次响应上轮换——
///    轮换会让多标签页、并发请求互相把对方的令牌作废。
class CsrfInterceptor implements AbstractInterceptor {
  final List<String> protectedMethods;
  final bool enabled;
  final int tokenMaxAge;
  final bool cookieSecure;
  final bool cookieHttpOnly;
  final String tokenHeader;
  final String tokenCookie;

  CsrfInterceptor._({
    this.protectedMethods = const ['POST', 'PUT', 'DELETE', 'PATCH'],
    this.enabled = true,
    this.tokenMaxAge = 3600000,
    this.cookieSecure = true,
    this.cookieHttpOnly = false,
    this.tokenHeader = 'X-CSRF-Token',
    this.tokenCookie = 'csrf_token',
  });

  static CsrfInterceptor _instance;

  static CsrfInterceptor instance({
    List<String> protectedMethods = const ['POST', 'PUT', 'DELETE', 'PATCH'],
    bool enabled = true,
    int tokenMaxAge = 3600000,
    bool cookieSecure = true,
    bool cookieHttpOnly = false,
    String tokenHeader = 'X-CSRF-Token',
    String tokenCookie = 'csrf_token',
  }) {
    return _instance ?? (_instance = CsrfInterceptor._(
      protectedMethods: protectedMethods,
      enabled: enabled,
      tokenMaxAge: tokenMaxAge,
      cookieSecure: cookieSecure,
      cookieHttpOnly: cookieHttpOnly,
      tokenHeader: tokenHeader,
      tokenCookie: tokenCookie,
    ));
  }

  /// 测试/重新初始化用：清空单例
  static void reset() => _instance = null;

  @override
  Future<bool> preHandle(HttpRequest req, HttpResponse res, InterceptorContext interceptorContext) async {
    if (!enabled) {
      return true;
    }
    // Cookie 必须在响应提交前写入：postHandle 执行时路由早已把响应写出，
    // 那时再 res.cookies.add 会抛 "HTTP headers are not mutable"，令牌永远下发不出去。
    _ensureToken(req, res);

    // 非受保护方法（GET/HEAD/OPTIONS 等）只负责下发令牌
    if (!protectedMethods.contains(req.method.toUpperCase())) {
      return true;
    }

    // 双提交令牌无法区分「同站不同子域」写入的 Cookie，必须再校验 Origin/Referer，
    // 否则攻击者可从可控子域覆盖 csrf_token 后发起跨站请求。
    if (!_isSameOriginRequest(req)) {
      await _reject(res, 'Cross-site request blocked');
      return false;
    }

    final requestToken = req.headers.value(tokenHeader);
    final cookieToken = _readCookie(req);

    if (requestToken == null || requestToken.isEmpty || cookieToken == null) {
      await _reject(res, 'CSRF Token missing');
      return false;
    }

    // 过期或畸形的令牌应返回 403，不能抛异常（否则会被兜成 500）
    final pureCookieToken = CsrfTokenGenerator.validateAndExtractToken(cookieToken, maxAge: tokenMaxAge);
    if (pureCookieToken == null) {
      await _reject(res, 'CSRF Token invalid or expired');
      return false;
    }

    if (!_constantTimeEquals(requestToken, pureCookieToken)) {
      await _reject(res, 'CSRF Token mismatch');
      return false;
    }

    return true;
  }

  @override
  void postHandle(HttpRequest req, HttpResponse res, InterceptorContext interceptorContext) {
    // 令牌已在 preHandle 中下发；此处保持空实现，避免响应提交后修改响应头
  }

  /// 客户端没有可用令牌时下发一枚
  void _ensureToken(HttpRequest req, HttpResponse res) {
    final existing = _readCookie(req);
    if (existing != null && CsrfTokenGenerator.validateAndExtractToken(existing, maxAge: tokenMaxAge) != null) {
      return;
    }

    String value = tokenMaxAge > 0
        ? CsrfTokenGenerator.generateWithTimestamp(maxAgeMilliseconds: tokenMaxAge)
        : CsrfTokenGenerator.generateWithTimestamp();

    Cookie cookie = Cookie(tokenCookie, value);
    // 双提交方案要求前端 JS 能读到 Cookie 再放进请求头，因此默认 httpOnly=false；
    // 仅服务端渲染、由模板注入令牌的场景可以把 cookieHttpOnly 打开。
    cookie.httpOnly = cookieHttpOnly;
    cookie.secure = cookieSecure;
    cookie.path = '/';
    if (tokenMaxAge > 0) {
      cookie.maxAge = tokenMaxAge ~/ 1000;
    }
    // 手动拼 Set-Cookie：当前 Dart SDK 的 Cookie 没有 sameSite 属性，
    // 但浏览器侧必须带上 SameSite=Lax 才能阻止跨站请求自动携带该 Cookie。
    String cookieHeader = '${cookie.name}=${cookie.value}; Path=/; SameSite=Lax';
    if (cookie.httpOnly) cookieHeader += '; HttpOnly';
    if (cookie.secure) cookieHeader += '; Secure';
    if (tokenMaxAge > 0) cookieHeader += '; Max-Age=${tokenMaxAge ~/ 1000}';
    res.headers.add(HttpHeaders.setCookieHeader, cookieHeader);
  }

  String _readCookie(HttpRequest req) {
    for (Cookie cookie in req.cookies) {
      if (cookie.name == tokenCookie) {
        return cookie.value;
      }
    }
    return null;
  }

  /// 校验请求来源与 Host 同源。
  ///
  /// 浏览器发出的跨站请求会带 `Origin`（部分场景只有 `Referer`），
  /// 两者都没有时视为非浏览器客户端（如服务端调用），不做限制。
  bool _isSameOriginRequest(HttpRequest req) {
    String host = req.headers.value(HttpHeaders.hostHeader);
    String source = req.headers.value('origin');
    if (source == null || source.isEmpty) {
      source = req.headers.value('referer');
    }
    if (source == null || source.isEmpty) {
      return true;
    }
    Uri uri = Uri.tryParse(source);
    if (uri == null || uri.host.isEmpty) {
      return false;
    }
    if (host == null || host.isEmpty) {
      return false;
    }
    String hostName = host;
    int colonIndex = host.lastIndexOf(':');
    if (colonIndex > 0 && !host.contains(']')) {
      hostName = host.substring(0, colonIndex);
    }
    return uri.host.toLowerCase() == hostName.toLowerCase();
  }

  Future<void> _reject(HttpResponse res, String message) async {
    res.headers.contentType = ContentType.json;
    res.statusCode = HttpStatus.forbidden;
    res.write(jsonEncode({'status': HttpStatus.forbidden, 'error': 'Forbidden', 'message': message}));
    await res.close();
  }

  /// 恒定时间字符串比较，避免按字节提前返回泄露令牌前缀
  static bool _constantTimeEquals(String a, String b) {
    if (a == null || b == null || a.length != b.length) {
      return false;
    }
    int diff = 0;
    for (int i = 0; i < a.length; i++) {
      diff |= a.codeUnitAt(i) ^ b.codeUnitAt(i);
    }
    return diff == 0;
  }
}
