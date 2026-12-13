import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:Q/src/security/auth/Authentication.dart';
import 'package:Q/src/security/SecurityUtils.dart';
import 'package:crypto/crypto.dart';

/// JWT Token 认证实现
class JwtAuthentication implements Authentication {
  final String secretKey;
  final int tokenExpiration;
  final Map<String, UserCredentials> userStore;
  final String issuer;
  final String audience;
  final bool includeUserIdInToken;

  /// 是否允许从 `?token=` 查询参数读取令牌。
  ///
  /// 默认关闭：查询串会进入代理/网关访问日志、浏览器历史和 Referer，
  /// 把 Bearer 令牌放进 URL 等于主动泄露。
  final bool allowQueryToken;

  /// 是否允许从 `auth_token` Cookie 读取令牌。
  ///
  /// 默认关闭：Cookie 认证必须配合 CSRF 防护，否则等价于把接口暴露给跨站请求。
  final bool allowCookieToken;

  /// 已吊销令牌的 jti -> 过期时间（epoch 秒）
  final Map<String, int> _revokedJti = <String, int>{};

  JwtAuthentication({
    this.secretKey,
    this.tokenExpiration = 3600,
    this.userStore = const {},
    this.issuer,
    this.audience,
    this.includeUserIdInToken = true,
    this.allowQueryToken = false,
    this.allowCookieToken = false,
  });

  @override
  Future<AuthenticationResult> authenticate(String username, String password) async {
    UserCredentials credentials = userStore[username];
    if (credentials == null) {
      return AuthenticationResult.failure('User not found');
    }

    if (!_verifyPassword(password, credentials.passwordHash)) {
      return AuthenticationResult.failure('Invalid password');
    }

    String token = _generateToken(username, credentials.roles, userId: credentials.userId);
    UserDetails userDetails = UserDetails(
      username: username,
      userId: credentials.userId,
      roles: credentials.roles,
      attributes: credentials.attributes,
    );

    return AuthenticationResult.success(
      token: token,
      userDetails: userDetails,
    );
  }

  @override
  Future<bool> validateToken(String token) async {
    try {
      List<String> parts = token.split('.');
      if (parts.length != 3) return false;

      // 明确限定算法：只接受 HS256，拒绝 none / 其他算法，避免算法混淆
      Map<String, dynamic> header = _decodeSegment(parts[0]);
      if (header == null) return false;
      if (header['alg'] != 'HS256') return false;
      if (header['typ'] != null && header['typ'] != 'JWT') return false;

      Map<String, dynamic> payload = _decodeSegment(parts[1]);
      if (payload == null) return false;

      // 验证过期时间
      int exp = payload['exp'];
      if (exp == null) return false;

      int now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
      if (now > exp) return false;

      // 验证签发时间（防止时间回溯攻击）
      int iat = payload['iat'];
      if (iat != null && iat > now + 60) {
        return false;
      }

      // 验证签发者（如果配置了）
      if (issuer != null) {
        String iss = payload['iss'];
        if (iss != issuer) return false;
      }

      // 验证受众（如果配置了）
      if (audience != null) {
        String aud = payload['aud'];
        if (aud != audience) return false;
      }

      // 已吊销的令牌（jti 黑名单）直接拒绝
      String jti = payload['jti'];
      if (jti != null) {
        int revokedExp = _revokedJti[jti];
        if (revokedExp != null && revokedExp >= now) return false;
      }

      // 验证签名：JWT 的签名输入是 "header.payload"，不是整条 token
      String expectedSignature = _createSignature('${parts[0]}.${parts[1]}');
      return SecurityUtils.secureCompare(expectedSignature, parts[2]);
    } catch (e) {
      return false;
    }
  }

  @override
  String extractToken(HttpRequest req) {
    // 从 Authorization 头中提取 token
    String authHeader = req.headers.value('Authorization');
    if (authHeader != null && authHeader.startsWith('Bearer ')) {
      return authHeader.substring(7);
    }

    // 查询参数与 Cookie 默认不参与 Bearer 认证：
    // `?token=` 会进日志/Referer，Cookie 需要配套 CSRF 防护，必须显式开启。
    if (allowQueryToken) {
      String token = req.uri.queryParameters['token'];
      if (token != null) return token;
    }

    if (allowCookieToken) {
      for (Cookie cookie in req.cookies) {
        if (cookie.name == 'auth_token') {
          return cookie.value;
        }
      }
    }

    return null;
  }

  @override
  Future<String> refreshToken(String token) async {
    bool isValid = await validateToken(token);
    if (!isValid) {
      throw Exception('Invalid token');
    }

    Map<String, dynamic> payload = _decodeToken(token);
    String username = payload['username'] ?? payload['sub'];
    String userId = payload['user_id']?.toString();
    List<String> roles = List<String>.from(payload['roles'] ?? []);

    // 轮换：旧令牌立即失效，避免刷新后旧 token 继续可用
    await revokeToken(token);

    return _generateToken(username, roles, userId: userId);
  }

  @override
  Future<void> revokeToken(String token) async {
    if (token == null) return;
    try {
      List<String> parts = token.split('.');
      if (parts.length != 3) return;
      Map<String, dynamic> payload = _decodeSegment(parts[1]);
      if (payload == null) return;
      String jti = payload['jti'];
      int exp = payload['exp'];
      if (jti == null) return;
      int now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
      // 过期的令牌本来就会被 validateToken 拒绝，无需继续占内存
      _revokedJti.removeWhere((String key, int value) => value < now);
      _revokedJti[jti] = exp is int ? exp : now + tokenExpiration;
    } catch (e) {
      // 非法 token 不需要吊销
    }
  }

  /// 从 token 中解析用户详情
  /// 
  /// [token] JWT token
  /// 
  /// 返回用户详情，如果 token 无效则返回 null
  Future<UserDetails> getUserDetailsFromToken(String token) async {
    try {
      // 先验证 token
      bool isValid = await validateToken(token);
      if (!isValid) {
        return null;
      }

      // 解析 token payload
      Map<String, dynamic> payload = _decodeToken(token);
      if (payload == null) {
        return null;
      }

      // 从 token payload 中提取用户信息
      String username = payload['username'] ?? payload['sub'];
      String userId = payload['user_id']?.toString();
      List<String> roles = List<String>.from(payload['roles'] ?? []);

      // 如果 token 中包含完整的用户信息，直接返回
      if (userId != null && username != null) {
        return UserDetails(
          username: username,
          userId: userId,
          roles: roles,
          attributes: {},
        );
      }

      // 否则从用户存储中获取完整的用户信息
      UserCredentials credentials = userStore[username];
      if (credentials == null) {
        return null;
      }

      return UserDetails(
        username: username,
        userId: credentials.userId,
        roles: roles,
        attributes: credentials.attributes,
      );
    } catch (e) {
      return null;
    }
  }

  String _generateToken(String username, List<String> roles, {String userId}) {
    Map<String, dynamic> header = {
      'alg': 'HS256',
      'typ': 'JWT',
    };

    int now = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    Map<String, dynamic> payload = {
      'sub': username,
      'username': username,
      'roles': roles,
      'iat': now,
      'exp': now + tokenExpiration,
      'jti': _generateJti(),
    };

    // 添加可选的标准字段
    if (includeUserIdInToken && userId != null) {
      payload['user_id'] = userId;
    }

    if (issuer != null) {
      payload['iss'] = issuer;
    }

    if (audience != null) {
      payload['aud'] = audience;
    }

    String encodedHeader = _base64UrlEncode(jsonEncode(header));
    String encodedPayload = _base64UrlEncode(jsonEncode(payload));
    String signature = _createSignature('$encodedHeader.$encodedPayload');

    return '$encodedHeader.$encodedPayload.$signature';
  }

  /// 生成 JWT ID (JTI)
  String _generateJti() {
    return SecurityUtils.generateUuid();
  }

  Map<String, dynamic> _decodeToken(String token) {
    try {
      List<String> parts = token.split('.');
      if (parts.length != 3) return null;
      return _decodeSegment(parts[1]);
    } catch (e) {
      return null;
    }
  }

  /// 解码单个 base64url 段（header / payload）。
  Map<String, dynamic> _decodeSegment(String segment) {
    try {
      dynamic decoded = jsonDecode(_base64UrlDecode(segment));
      return decoded is Map ? Map<String, dynamic>.from(decoded) : null;
    } catch (e) {
      return null;
    }
  }

  /// 按 RFC 7518 计算 HS256 签名：base64url(HMAC-SHA256(key, "header.payload"))，
  /// 不带 padding。
  String _createSignature(String data) {
    var hmac = Hmac(sha256, utf8.encode(secretKey));
    var digest = hmac.convert(utf8.encode(data));
    return base64Url.encode(digest.bytes).replaceAll('=', '');
  }

  String _base64UrlEncode(String input) {
    return base64Url.encode(utf8.encode(input));
  }

  String _base64UrlDecode(String input) {
    return utf8.decode(base64Url.decode(input));
  }

  bool _verifyPassword(String password, String passwordHash) {
    if (passwordHash == null || passwordHash.isEmpty) return false;
    // 新格式（PBKDF2）与旧格式（salt:sha256hex）统一交给 SecurityUtils 校验
    if (passwordHash.startsWith('pbkdf2_sha256\$') || passwordHash.contains(':')) {
      return SecurityUtils.verifyPassword(password, passwordHash);
    }
    // 兼容历史的无盐 sha256 存储，比较过程保持恒定时间
    var digest = sha256.convert(utf8.encode(password ?? ''));
    return SecurityUtils.secureCompare(digest.toString(), passwordHash);
  }
}

/// 用户凭据
class UserCredentials {
  final String userId;
  final String passwordHash;
  final List<String> roles;
  final Map<String, dynamic> attributes;

  UserCredentials({
    this.userId,
    this.passwordHash,
    this.roles = const [],
    this.attributes = const {},
  });
}
