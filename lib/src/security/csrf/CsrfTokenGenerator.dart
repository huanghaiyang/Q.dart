import 'dart:math';
import 'dart:convert';

/// CSRF 令牌生成器
///
/// 采用无状态「双提交 Cookie」方案：令牌本体（随机串 + 签发时间）经
/// base64Url 编码后写入 Cookie，服务端不保存任何状态，因此多实例部署天然可用。
/// 校验时只需把请求头里的令牌与 Cookie 解码后的随机串比对。
class CsrfTokenGenerator {
  static const String _chars = 'AaBbCcDdEeFfGgHhIiJjKkLlMmNnOoPpQqRrSsTtUuVvWwXxYyZz1234567890';
  static final Random _rnd = Random.secure();

  /// 生成 CSRF 随机令牌
  static String generate({int length = 32}) {
    return String.fromCharCodes(Iterable.generate(
      length,
      (_) => _chars.codeUnitAt(_rnd.nextInt(_chars.length)),
    ));
  }

  /// 生成带过期时间的令牌（expirySeconds 为秒）
  static String generateWithExpiry({int length = 32, int expirySeconds = 3600}) {
    final token = generate(length: length);
    final issuedAt = DateTime.now().millisecondsSinceEpoch;
    final payload = <String, dynamic>{
      'token': token,
      'issuedAt': issuedAt,
      'expiry': issuedAt + expirySeconds * 1000,
    };
    return base64UrlEncode(utf8.encode(jsonEncode(payload)));
  }

  /// 生成带签发时间的令牌
  ///
  /// [maxAgeMilliseconds] 与 `security.csrf.tokenMaxAge` 同单位（毫秒），
  /// 只在服务端校验使用，不会写进 Cookie 属性；为 null 或非正数时不写入过期时间。
  static String generateWithTimestamp({int length = 32, int maxAgeMilliseconds}) {
    final token = generate(length: length);
    final issuedAt = DateTime.now().millisecondsSinceEpoch;
    final payload = <String, dynamic>{
      'token': token,
      'issuedAt': issuedAt,
    };
    if (maxAgeMilliseconds != null && maxAgeMilliseconds > 0) {
      payload['expiry'] = issuedAt + maxAgeMilliseconds;
    }
    return base64UrlEncode(utf8.encode(jsonEncode(payload)));
  }

  /// 提取令牌随机串；解码失败时原样返回（兼容不使用编码的旧客户端）
  static String extractToken(String token) {
    if (token == null) {
      return null;
    }
    try {
      final payload = _decode(token);
      final value = payload == null ? null : payload['token'];
      return value is String ? value : token;
    } catch (e) {
      return token;
    }
  }

  /// 检查令牌是否过期
  ///
  /// [maxAge] 单位为毫秒，与配置 `security.csrf.tokenMaxAge` 一致。
  /// 优先按令牌内嵌的 `issuedAt + maxAge` 判断；没有 `issuedAt` 时回落到内嵌 `expiry`。
  /// 两者都没有时无法判定，视为未过期（不因为缺少元数据把正常请求挡成 403）。
  static bool isExpired(String token, {int maxAge = 3600000}) {
    if (token == null) {
      return true;
    }
    final payload = _decode(token);
    if (payload == null) {
      // 非编码令牌：没有时间信息可用，交给上层按「原样比对」处理
      return false;
    }
    final now = DateTime.now().millisecondsSinceEpoch;
    final expiry = payload['expiry'];
    if (expiry is num && expiry.toInt() < now) {
      return true;
    }
    final issuedAt = payload['issuedAt'];
    if (issuedAt is num && maxAge != null && maxAge > 0) {
      return now - issuedAt.toInt() > maxAge;
    }
    return false;
  }

  /// 验证令牌是否与期望的随机串一致
  static bool validateToken(String token, String expectedToken) {
    final extractedToken = extractToken(token);
    return extractedToken != null && extractedToken == expectedToken;
  }

  /// 验证并提取令牌
  ///
  /// 过期或格式非法时返回 `null`（调用方据此返回 403），不抛异常——
  /// 抛异常会被框架的统一异常处理捕获成 500，把客户端的错误变成服务端错误。
  static String validateAndExtractToken(String token, {int maxAge = 3600000}) {
    if (token == null || token.isEmpty) {
      return null;
    }
    final payload = _decode(token);
    if (payload == null) {
      return null;
    }
    if (isExpired(token, maxAge: maxAge)) {
      return null;
    }
    final pure = payload['token'];
    return (pure is String && pure.isNotEmpty) ? pure : null;
  }

  static Map _decode(String token) {
    try {
      final dynamic payload = jsonDecode(utf8.decode(base64Url.decode(token)));
      return payload is Map ? payload : null;
    } catch (e) {
      return null;
    }
  }
}