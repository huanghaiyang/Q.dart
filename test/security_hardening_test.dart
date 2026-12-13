import 'dart:convert';

import 'package:Q/src/cache/CacheSecurityUtils.dart';
import 'package:Q/src/cache/RateLimiter.dart';
import 'package:Q/src/cors/CorsConfigure.dart';
import 'package:Q/src/database/SqlFragmentValidator.dart';
import 'package:Q/src/security/SecurityUtils.dart';
import 'package:Q/src/security/auth/Authentication.dart';
import 'package:Q/src/security/auth/JwtAuthentication.dart';
import 'package:Q/src/security/xss/XssFilter.dart';
import 'package:crypto/crypto.dart';
import 'package:test/test.dart';

/// 安全审计修复项的回归用例（2026-12-13）。
void main() {
  group('JWT 验签', () {
    JwtAuthentication auth;
    String token;

    setUp(() async {
      Map<String, UserCredentials> store = <String, UserCredentials>{};
      store['alice'] = UserCredentials(
        userId: '1',
        passwordHash: SecurityUtils.hashPassword('s3cret'),
        roles: <String>['user'],
      );
      auth = JwtAuthentication(
        secretKey: 'test-secret-key',
        tokenExpiration: 600,
        userStore: store,
      );
      AuthenticationResult result = await auth.authenticate('alice', 's3cret');
      expect(result.success, isTrue);
      token = result.token;
    });

    test('自己签发的 token 能通过校验', () async {
      expect(await auth.validateToken(token), isTrue);
    });

    test('篡改 payload 后校验失败', () async {
      List<String> parts = token.split('.');
      Map<String, dynamic> payload = jsonDecode(utf8.decode(base64Url.decode(base64Url.normalize(parts[1]))));
      payload['roles'] = <String>['admin'];
      String forgedPayload = base64Url.encode(utf8.encode(jsonEncode(payload))).replaceAll('=', '');
      String forged = '${parts[0]}.$forgedPayload.${parts[2]}';
      expect(await auth.validateToken(forged), isFalse);
    });

    test('alg 为 none 的 token 被拒绝', () async {
      String header = base64Url.encode(utf8.encode(jsonEncode({'alg': 'none', 'typ': 'JWT'}))).replaceAll('=', '');
      List<String> parts = token.split('.');
      expect(await auth.validateToken('$header.${parts[1]}.${parts[2]}'), isFalse);
    });

    test('吊销后 token 立即失效', () async {
      await auth.revokeToken(token);
      expect(await auth.validateToken(token), isFalse);
    });

    test('刷新会作废旧 token 并签发新 token', () async {
      String refreshed = await auth.refreshToken(token);
      expect(await auth.validateToken(token), isFalse);
      expect(await auth.validateToken(refreshed), isTrue);
    });

    test('登录时使用错误密码失败', () async {
      AuthenticationResult result = await auth.authenticate('alice', 'wrong');
      expect(result.success, isFalse);
    });
  });

  group('口令哈希', () {
    test('输出 PBKDF2 格式且可校验', () {
      String hash = SecurityUtils.hashPassword('p@ssw0rd');
      expect(hash.startsWith('pbkdf2_sha256\$'), isTrue);
      expect(SecurityUtils.verifyPassword('p@ssw0rd', hash), isTrue);
      expect(SecurityUtils.verifyPassword('p@ssw0rD', hash), isFalse);
    });

    test('相同口令两次哈希结果不同（随机盐）', () {
      expect(SecurityUtils.hashPassword('same'), isNot(SecurityUtils.hashPassword('same')));
    });

    test('兼容旧的 salt:sha256hex 格式', () {
      // 旧实现：sha256(password + salt) 再迭代 10000 次
      String legacy = _legacyHash('legacy-pw', 'saltysalt', 10000);
      expect(SecurityUtils.verifyPassword('legacy-pw', legacy), isTrue);
      expect(SecurityUtils.verifyPassword('wrong', legacy), isFalse);
    });

    test('UUID 版本位与变体位符合 RFC 4122', () {
      String uuid = SecurityUtils.generateUuid();
      expect(RegExp(r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$').hasMatch(uuid), isTrue, reason: uuid);
    });
  });

  group('缓存加密', () {
    const String key = 'unit-test-key';

    test('密文中不出现明文', () {
      String cipher = CacheSecurityUtils.encrypt('card=6222020200112233445', key);
      expect(cipher.startsWith(CacheSecurityUtils.VERSION_PREFIX), isTrue);
      expect(cipher.contains('6222020200112233445'), isFalse);
      String raw = utf8.decode(base64Decode(cipher.substring(CacheSecurityUtils.VERSION_PREFIX.length)), allowMalformed: true);
      expect(raw.contains('6222020200112233445'), isFalse);
    });

    test('正确密钥可还原，错误密钥返回 null', () {
      String cipher = CacheSecurityUtils.encrypt('hello 缓存', key);
      expect(CacheSecurityUtils.decrypt(cipher, key), 'hello 缓存');
      expect(CacheSecurityUtils.decrypt(cipher, 'other-key'), isNull);
    });

    test('篡改密文导致认证失败', () {
      String cipher = CacheSecurityUtils.encrypt('tamper-me', key);
      String body = cipher.substring(CacheSecurityUtils.VERSION_PREFIX.length);
      List<int> payload = base64Decode(body);
      payload[payload.length - 1] ^= 0x01;
      String tampered = CacheSecurityUtils.VERSION_PREFIX + base64Encode(payload);
      expect(CacheSecurityUtils.decrypt(tampered, key), isNull);
    });

    test('empty key 被拒绝', () {
      expect(() => CacheSecurityUtils.encrypt('x', ''), throwsArgumentError);
    });

    test('缓存键不再发生有损碰撞', () {
      expect(CacheSecurityUtils.sanitizeKey('user/1'), isNot(CacheSecurityUtils.sanitizeKey('user_1')));
      String longA = 'k' * 200 + 'A';
      String longB = 'k' * 200 + 'B';
      expect(CacheSecurityUtils.sanitizeKey(longA), isNot(CacheSecurityUtils.sanitizeKey(longB)));
      // 安全 key 保持原样，便于排查
      expect(CacheSecurityUtils.sanitizeKey('user:1'), 'user:1');
    });
  });

  group('CORS', () {
    test('默认不限制来源时回 *', () {
      expect(CorsConfigure().resolveOrigin('https://evil.example'), '*');
    });

    test('开启凭证但未配置来源时拒绝回显', () {
      CorsConfigure cors = CorsConfigure(allowedCredentials: 'true');
      expect(cors.resolveOrigin('https://evil.example'), '');
      expect(cors.responseHeaders('https://evil.example').containsKey('Access-Control-Allow-Credentials'), isFalse);
      expect(cors.isOriginAllowed('https://evil.example'), isFalse);
    });

    test('配置来源后只回显白名单', () {
      CorsConfigure cors = CorsConfigure(allowedOrigins: <String>['https://app.example'], allowedCredentials: 'true');
      expect(cors.resolveOrigin('https://app.example'), 'https://app.example');
      expect(cors.resolveOrigin('https://evil.example'), '');
    });
  });

  group('SQL 片段校验', () {
    test('合法占位符条件通过', () {
      expect(SqlFragmentValidator.requireSafeWhere('name = ? AND age > ?'), 'name = ? AND age > ?');
      expect(SqlFragmentValidator.requireSafeWhere('id IN (?, ?)'), 'id IN (?, ?)');
      expect(SqlFragmentValidator.requireSafeOrderBy('created_at DESC, id ASC'), 'created_at DESC, id ASC');
    });

    test('注入尝试被拒绝', () {
      expect(() => SqlFragmentValidator.requireSafeWhere("name = 'x' OR '1'='1'"), throwsArgumentError);
      expect(() => SqlFragmentValidator.requireSafeWhere('1=1; DROP TABLE users'), throwsArgumentError);
      expect(() => SqlFragmentValidator.requireSafeWhere('id = ? -- comment'), throwsArgumentError);
      expect(() => SqlFragmentValidator.requireSafeWhere('id = (SELECT 1)'), throwsArgumentError);
      expect(() => SqlFragmentValidator.requireSafeOrderBy('id; DROP TABLE users'), throwsArgumentError);
      expect(() => SqlFragmentValidator.requireSafeOrderBy('(SELECT 1)'), throwsArgumentError);
    });

    test('非法标识符被拒绝', () {
      expect(() => SqlFragmentValidator.requireIdentifier('users; DROP'), throwsArgumentError);
      expect(SqlFragmentValidator.requireIdentifier('public.users'), 'public.users');
    });
  });

  group('速率限制内存', () {
    test('计数表不超过容量上限', () async {
      RateLimiter limiter = RateLimiter(maxRequests: 1000, maxKeys: 10);
      for (int i = 0; i < 100; i++) {
        await limiter.allow('key-$i');
      }
      // 逐个查询不会创建新条目，扫描总量即可间接验证容量
      int existing = 0;
      for (int i = 0; i < 100; i++) {
        if (await limiter.getRequestCount('key-$i') > 0) existing++;
      }
      expect(existing <= 10, isTrue, reason: 'existing=$existing');
    });
  });

  group('XSS 变形绕过', () {
    test('HTML 实体编码的伪协议被识别', () {
      expect(XssFilter.containsXss('javas&#99;ript:alert(1)'), isTrue);
      expect(XssFilter.containsXss('javas&#x63;ript:alert(1)'), isTrue);
      expect(XssFilter.containsXss('java&Tab;script:alert(1)'), isTrue);
    });

    test('控制字符分隔的伪协议被识别', () {
      expect(XssFilter.containsXss('javas\tcript:alert(1)'), isTrue);
      expect(XssFilter.containsXss('java\nscript:alert(1)'), isTrue);
    });

    test('净化后不再包含可执行的伪协议', () {
      String sanitized = XssFilter.sanitize('<a href="javas&#99;ript:alert(1)">x</a>');
      expect(sanitized.toLowerCase().contains('javascript:'), isFalse);
      // 实体里的 & 被二次转义，浏览器解码后只会得到字面量，不会还原成伪协议
      expect(sanitized.contains('&amp;#99;'), isTrue);
      expect(XssFilter.sanitize('javascript:alert(1)').toLowerCase().contains('javascript:'), isFalse);
    });

    test('正常文本不被误判', () {
      expect(XssFilter.containsXss('one = 1'), isFalse);
      expect(XssFilter.containsXss('only = true'), isFalse);
      expect(XssFilter.containsXss('java script: 是一门语言'), isFalse);
    });
  });
}

String _legacyHash(String password, String salt, int iterations) {
  var digest = sha256.convert(utf8.encode(password + salt));
  for (int i = 1; i < iterations; i++) {
    digest = sha256.convert(utf8.encode(digest.toString() + salt));
  }
  return '$salt:$digest';
}