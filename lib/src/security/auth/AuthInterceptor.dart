import 'dart:io';

import 'package:Q/src/aware/InterceptorContext.dart';
import 'package:Q/src/interceptor/AbstractInterceptor.dart';
import 'package:Q/src/security/auth/Authentication.dart';
import 'package:Q/src/security/auth/Authorization.dart';

/// 认证授权拦截器
class AuthInterceptor implements AbstractInterceptor {
  final Authentication authentication;
  final Authorization authorization;
  final List<String> publicPaths;
  final Map<String, List<String>> pathRoles;
  final String tokenHeader;

  AuthInterceptor._({
    this.authentication,
    this.authorization,
    this.publicPaths = const [],
    this.pathRoles = const {},
    this.tokenHeader = 'Authorization',
  });

  static AuthInterceptor _instance;

  /// 重置单例（测试或重新配置时使用）
  static void reset() {
    _instance = null;
  }

  static AuthInterceptor instance({
    Authentication authentication,
    Authorization authorization,
    List<String> publicPaths = const [],
    Map<String, List<String>> pathRoles = const {},
    String tokenHeader = 'Authorization',
  }) {
    // 已存在实例时，如果本次传入了新的认证/授权配置而单例仍是旧配置，
    // 直接复用会让「测试环境弱配置」悄悄带到生产，这里改为按新配置重建。
    bool authenticationChanged =
        authentication != null && !identical(_instance?.authentication, authentication);
    bool authorizationChanged =
        authorization != null && !identical(_instance?.authorization, authorization);
    if (_instance != null && (authenticationChanged || authorizationChanged)) {
      _instance = null;
    }
    return _instance ?? (_instance = AuthInterceptor._(
      authentication: authentication,
      authorization: authorization,
      publicPaths: publicPaths,
      pathRoles: pathRoles,
      tokenHeader: tokenHeader,
    ));
  }

  @override
  Future<bool> preHandle(HttpRequest req, HttpResponse res, InterceptorContext interceptorContext) async {
    String path = req.uri.path;

    // 检查是否是公开路径
    if (_isPublicPath(path)) {
      return true;
    }

    // 如果没有配置认证，允许访问
    if (authentication == null) {
      return true;
    }

    // 提取 token
    String token = authentication.extractToken(req);
    if (token == null) {
      token = req.headers.value(tokenHeader);
    }

    if (token == null) {
      res.statusCode = HttpStatus.unauthorized;
      res.write('Authentication required');
      await res.close();
      return false;
    }

    // 验证 token
    bool isValid = await authentication.validateToken(token);
    if (!isValid) {
      res.statusCode = HttpStatus.unauthorized;
      res.write('Invalid or expired token');
      await res.close();
      return false;
    }

    // 检查角色权限
    // 按最长前缀匹配角色规则：`/api/admin` 的规则同样覆盖 `/api/admin/users`，
    // 避免只在精确路径上做校验、子路径直接绕过。
    List<String> requiredRoles = authorization != null ? _requiredRolesFor(path) : null;
    if (requiredRoles != null) {
      // 从 token 中获取用户详情
      UserDetails userDetails = await authentication.getUserDetailsFromToken(token);
      if (userDetails == null) {
        res.statusCode = HttpStatus.forbidden;
        res.write('Unable to verify user permissions');
        await res.close();
        return false;
      }

      if (requiredRoles.isEmpty) {
        return true;
      }

      // 检查用户是否拥有任意一个所需角色
      bool hasPermission = await authorization.hasAnyRole(userDetails, requiredRoles);
      if (!hasPermission) {
        res.statusCode = HttpStatus.forbidden;
        res.write('Access denied: insufficient permissions');
        await res.close();
        return false;
      }
    }

    return true;
  }

  @override
  void postHandle(HttpRequest req, HttpResponse res, InterceptorContext interceptorContext) {
    // 添加安全响应头
    res.headers.set('Cache-Control', 'no-store, no-cache, must-revalidate, proxy-revalidate');
    res.headers.set('Pragma', 'no-cache');
    res.headers.set('Expires', '0');
  }

  bool _isPublicPath(String path) {
    for (String publicPath in publicPaths) {
      if (publicPath == null || publicPath.isEmpty) continue;
      if (publicPath == '*') {
        return true;
      }
      if (publicPath.endsWith('/*')) {
        // `/api/public/*` 只匹配该段及其子路径，不能顺带放行 `/api/publicAdmin`
        String prefix = publicPath.substring(0, publicPath.length - 2);
        if (path == prefix || path.startsWith('$prefix/')) {
          return true;
        }
      } else if (publicPath.endsWith('*')) {
        String prefix = publicPath.substring(0, publicPath.length - 1);
        if (path.startsWith(prefix)) {
          return true;
        }
      } else if (path == publicPath) {
        return true;
      }
    }
    return false;
  }

  /// 返回该路径命中的角色规则（最长前缀优先），未命中返回 null。
  List<String> _requiredRolesFor(String path) {
    String matchedKey;
    int matchedLength = -1;
    pathRoles.forEach((String key, List<String> roles) {
      if (key == null || key.isEmpty) return;
      String prefix = key;
      bool matched;
      if (key.endsWith('/**')) {
        prefix = key.substring(0, key.length - 3);
        matched = path == prefix || path.startsWith('$prefix/');
      } else if (key.endsWith('*')) {
        prefix = key.substring(0, key.length - 1);
        matched = path.startsWith(prefix);
      } else {
        // 精确路径规则同时覆盖其子路径，避免 `/api/admin` 配了角色、
        // `/api/admin/users` 却完全不校验的情况。
        matched = path == key || path.startsWith('$key/');
      }
      if (matched && prefix.length > matchedLength) {
        matchedLength = prefix.length;
        matchedKey = key;
      }
    });
    return matchedKey == null ? null : pathRoles[matchedKey];
  }
}
