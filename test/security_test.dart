import 'dart:convert';

import 'package:Q/src/cache/CacheManagerImpl.dart';
import 'package:Q/src/cache/RedisCache.dart';
import 'package:Q/src/security/csrf/CsrfTokenGenerator.dart';
import 'package:test/test.dart';

/// CSRF 令牌生成器与 Redis 缓存的回归用例。
void main() {
  group('CsrfTokenGenerator', () {
    test('生成的令牌可提取随机串且未过期', () {
      String token = CsrfTokenGenerator.generateWithTimestamp(maxAgeMilliseconds: 60000);
      String pure = CsrfTokenGenerator.extractToken(token);
      expect(pure, isNotNull);
      expect(pure.isEmpty, isFalse);
      expect(pure == token, isFalse);
      expect(CsrfTokenGenerator.isExpired(token, maxAge: 60000), isFalse);
      expect(CsrfTokenGenerator.validateAndExtractToken(token, maxAge: 60000), pure);
    });

    test('过期令牌返回 null 而不是抛异常', () {
      String token = _tokenIssuedAgo(120000);
      expect(CsrfTokenGenerator.isExpired(token, maxAge: 60000), isTrue);
      expect(CsrfTokenGenerator.validateAndExtractToken(token, maxAge: 60000), isNull);
    });

    test('畸形与空令牌返回 null', () {
      expect(CsrfTokenGenerator.validateAndExtractToken(null, maxAge: 1000), isNull);
      expect(CsrfTokenGenerator.validateAndExtractToken('', maxAge: 1000), isNull);
      expect(CsrfTokenGenerator.validateAndExtractToken('!!!not-base64!!!', maxAge: 1000), isNull);
      // 能 base64 解码但不是合法 payload
      String fake = base64UrlEncode(utf8.encode('just-a-random-string'));
      expect(CsrfTokenGenerator.validateAndExtractToken(fake, maxAge: 1000), isNull);
    });

    test('maxAge 为毫秒单位', () {
      String token = _tokenIssuedAgo(10);
      expect(CsrfTokenGenerator.isExpired(token, maxAge: 60000), isFalse);
      expect(CsrfTokenGenerator.isExpired(token, maxAge: 1), isTrue);
    });

    test('validateToken 按随机串比对', () {
      String token = CsrfTokenGenerator.generateWithTimestamp(maxAgeMilliseconds: 60000);
      String pure = CsrfTokenGenerator.extractToken(token);
      expect(CsrfTokenGenerator.validateToken(token, pure), isTrue);
      expect(CsrfTokenGenerator.validateToken(token, 'other'), isFalse);
    });
  });

  group('RedisCache', () {
    test('字符串按原样往返，不会被 jsonDecode 变成 int', () async {
      FakeRedisClient client = FakeRedisClient();
      RedisCache<String, String> cache = RedisCache(client);
      await cache.set('k', '123');
      String value = await cache.get('k');
      expect(value, '123');
      expect(value is String, isTrue);
    });

    test('Map 与 List 往返保持结构', () async {
      FakeRedisClient client = FakeRedisClient();
      RedisCache<String, dynamic> cache = RedisCache(client);
      await cache.set('m', {'a': 1, 'b': [1, 2]});
      dynamic value = await cache.get('m');
      expect(value['a'], 1);
      expect(value['b'], [1, 2]);
    });

    test('ttl 小于 1 秒向上取整到 1 秒，不会发 setex(0)', () async {
      FakeRedisClient client = FakeRedisClient();
      RedisCache<String, String> cache = RedisCache(client);
      await cache.set('k', 'v2', ttl: Duration(milliseconds: 200));
      expect(client.setexCalls.length, 1);
      expect(client.setexCalls.first['seconds'], 1);
      expect(await cache.contains('k'), isTrue);
    });

    test('ttl 向上取整到 1 秒', () async {
      FakeRedisClient client = FakeRedisClient();
      RedisCache<String, String> cache = RedisCache(client);
      await cache.set('k', 'v', ttl: Duration(milliseconds: 1500));
      expect(client.setexCalls.length, 1);
      expect(client.setexCalls.first['seconds'], 1);
    });

    test('size/clear 只操作带前缀的键', () async {
      FakeRedisClient client = FakeRedisClient();
      RedisCache<String, String> cache = RedisCache(client, prefix: 'app:');
      await cache.set('a', '1');
      await cache.set('b', '2');
      await client.set('other:key', 'x');
      expect(await cache.size(), 2);
      await cache.clear();
      expect(await cache.size(), 0);
      expect(await client.get('other:key'), 'x');
    });
  });

  group('CacheManagerImpl', () {
    test('requireRedis 缺少客户端时立即报错', () {
      expect(() => CacheManagerImpl.requireRedis(null, null), throwsStateError);
    });
  });
}

/// 构造一枚 `agoMs` 毫秒之前签发、且内嵌 expiry 已过期的令牌
String _tokenIssuedAgo(int agoMs) {
  final int now = DateTime.now().millisecondsSinceEpoch;
  final int issuedAt = now - agoMs;
  Map<String, dynamic> payload = {
    'token': CsrfTokenGenerator.generate(),
    'issuedAt': issuedAt,
    'expiry': issuedAt + 3600000,
  };
  return base64UrlEncode(utf8.encode(jsonEncode(payload)));
}

class FakeRedisClient implements RedisClient {
  final Map<String, String> store = {};
  final List<Map<String, dynamic>> setexCalls = [];

  @override
  Future<String> get(String key) async => store[key];

  @override
  Future<void> set(String key, String value) async {
    store[key] = value;
  }

  @override
  Future<void> setex(String key, int seconds, String value) async {
    if (seconds <= 0) {
      throw StateError('invalid expire time');
    }
    setexCalls.add({'key': key, 'seconds': seconds});
    store[key] = value;
  }

  @override
  Future<void> del(List<String> keys) async {
    keys.forEach(store.remove);
  }

  @override
  Future<List<String>> keys(String pattern) async {
    String prefix = pattern.endsWith('*') ? pattern.substring(0, pattern.length - 1) : pattern;
    return store.keys.where((k) => k.startsWith(prefix)).toList();
  }

  @override
  Future<int> exists(String key) async => store.containsKey(key) ? 1 : 0;

  @override
  Future<void> close() async {}
}