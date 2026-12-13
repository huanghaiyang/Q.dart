import 'dart:convert';

import 'Cache.dart';

/// Redis 缓存实现
///
/// `RedisClient` 是接口而不是内置实现：框架不绑定具体 redis 客户端库，
/// 由应用注入（例如 `redis` 包）。想要「配置了 redis 就必须连上」的语义，
/// 应该用 [CacheManagerImpl.requireRedis] 而不是静默降级到内存缓存。
class RedisCache<K, V> implements Cache<K, V> {
  final RedisClient _client;
  final String _prefix;

  RedisCache(this._client, {String prefix = 'cache:'}) : _prefix = prefix;

  @override
  Future<V> get(K key) async {
    final value = await _client.get(_getKey(key));
    if (value == null) {
      return null;
    }
    return _deserialize(value) as V;
  }

  @override
  Future<void> set(K key, V value, {Duration ttl}) async {
    final redisKey = _getKey(key);
    final redisValue = _serialize(value);

    if (ttl == null) {
      await _client.set(redisKey, redisValue);
      return;
    }
    // ttl 小于 1 秒时 setex 会收到 0 被 redis 直接拒绝（ERR invalid expire time），
    // 语义上是「立刻过期」，直接删除更稳妥。
    if (ttl.inMilliseconds <= 0) {
      await remove(key);
      return;
    }
    int seconds = ttl.inSeconds;
    if (seconds < 1) {
      seconds = 1;
    }
    await _client.setex(redisKey, seconds, redisValue);
  }

  @override
  Future<void> remove(K key) async {
    await _client.del([_getKey(key)]);
  }

  @override
  Future<void> clear() async {
    final keys = await _client.keys('$_prefix*');
    if (keys.isNotEmpty) {
      await _client.del(keys);
    }
  }

  @override
  Future<bool> contains(K key) async {
    final exists = await _client.exists(_getKey(key));
    return exists > 0;
  }

  @override
  Future<int> size() async {
    final keys = await _client.keys('$_prefix*');
    return keys.length;
  }

  /// 获取带前缀的键
  String _getKey(K key) => '$_prefix$key';

  /// 序列化值
  ///
  /// 用带类型标记的 JSON 包装，避免 String 与「长得像 JSON 的字符串」在
  /// 读取时被 `jsonDecode` 变成 Map/int，进而 `as V` 抛 CastError。
  String _serialize(V value) {
    if (value == null) {
      return null;
    }
    if (value is String) {
      return jsonEncode({'t': 's', 'v': value});
    }
    return jsonEncode({'t': 'j', 'v': value});
  }

  /// 反序列化值
  dynamic _deserialize(String value) {
    if (value == null) {
      return null;
    }
    try {
      final dynamic envelope = jsonDecode(value);
      if (envelope is Map && envelope['t'] == 's') {
        return envelope['v'];
      }
      if (envelope is Map && envelope['t'] == 'j') {
        return envelope['v'];
      }
      // 兼容没有类型标记的旧数据
      return envelope;
    } catch (e) {
      return value;
    }
  }
}

/// Redis 客户端接口
abstract class RedisClient {
  Future<String> get(String key);

  Future<void> set(String key, String value);

  Future<void> setex(String key, int seconds, String value);

  Future<void> del(List<String> keys);

  /// 注意：`keys` 在大库上是 O(N) 阻塞命令，生产环境建议客户端用 SCAN 实现
  Future<List<String>> keys(String pattern);

  Future<int> exists(String key);

  Future<void> close();
}