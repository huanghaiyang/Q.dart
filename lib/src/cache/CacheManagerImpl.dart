import 'dart:async';
import 'package:synchronized/synchronized.dart';

import 'Cache.dart';
import 'InMemoryCache.dart';
import 'RedisCache.dart';
import 'SecureCacheWrapper.dart';
import 'RateLimiter.dart';
import 'package:Q/src/configure/CacheConfigure.dart';

/// 缓存管理器实现
class CacheManagerImpl implements CacheManager {
  final Map<String, Cache> _caches = {};
  final Lock _lock = Lock();
  RedisClient _redisClient;
  final RateLimiter _rateLimiter;
  final String _encryptionKey;
  final bool _enableSecurity;
  final Duration _defaultTtl;
  final bool _requireRedis;

  CacheManagerImpl({
    RedisClient redisClient,
    RateLimiter rateLimiter,
    String encryptionKey,
    bool enableSecurity = true,
    Duration defaultTtl,
    bool requireRedis = false,
  }) :
    _redisClient = redisClient,
    _rateLimiter = rateLimiter ?? RateLimiter(),
    _encryptionKey = encryptionKey,
    _enableSecurity = enableSecurity,
    _defaultTtl = defaultTtl ?? Duration(seconds: 300),
    _requireRedis = requireRedis {
    if (_enableSecurity && (_encryptionKey == null || _encryptionKey.isEmpty)) {
      throw ArgumentError(
          'CacheManagerImpl: 开启缓存安全（enableSecurity=true）时必须显式配置 encryptionKey，'
          '禁止使用内置默认密钥');
    }
  }

  /// 必须使用 Redis 的构造方式：没有客户端就在启动期报错，不静默降级到内存缓存。
  /// 多实例部署时静默降级会让各实例各存一份，缓存击穿和脏读都无声发生。
  factory CacheManagerImpl.requireRedis(CacheConfigure configure, RedisClient client) {
    if (client == null) {
      throw StateError('CacheManagerImpl.requireRedis: RedisClient 不能为空');
    }
    return CacheManagerImpl(
      redisClient: client,
      requireRedis: true,
      rateLimiter: RateLimiter(
        maxRequests: configure.rateLimit.maxRequests,
        window: Duration(seconds: configure.rateLimit.window),
      ),
      encryptionKey: configure.security.encryptionKey,
      enableSecurity: configure.security.enabled,
      defaultTtl: Duration(seconds: configure.defaultTtl),
    );
  }
  
  /// 从CacheConfigure创建CacheManagerImpl
  factory CacheManagerImpl.fromConfigure(CacheConfigure configure) {
    return CacheManagerImpl(
      redisClient: null, // Redis客户端需要单独设置
      rateLimiter: RateLimiter(
        maxRequests: configure.rateLimit.maxRequests,
        window: Duration(seconds: configure.rateLimit.window),
      ),
      encryptionKey: configure.security.encryptionKey,
      enableSecurity: configure.security.enabled,
      defaultTtl: Duration(seconds: configure.defaultTtl),
    );
  }
  
  @override
  Future<Cache> getCache(String name) async {
    if (_requireRedis && _redisClient == null) {
      throw StateError('CacheManagerImpl 以 requireRedis 创建，但 RedisClient 尚未设置');
    }
    return await _lock.synchronized(() async {
      if (!_caches.containsKey(name)) {
        Cache cache;
        if (_redisClient != null) {
          // 使用 Redis 缓存
          cache = RedisCache(_redisClient);
        } else {
          // 使用内存缓存
          cache = InMemoryCache(defaultTtl: _defaultTtl);
        }
        
        // 包装为安全缓存
        if (_enableSecurity) {
          cache = SecureCacheWrapper(
            cache,
            rateLimiter: _rateLimiter,
            encryptionKey: _encryptionKey
          );
        }
        
        _caches[name] = cache;
      }
      return _caches[name];
    });
  }
  
  @override
  Future<void> close() async {
    await _lock.synchronized(() async {
      for (final cache in _caches.values) {
        if (cache is RedisCache) {
          // 关闭 Redis 连接
        }
      }
      _caches.clear();
      if (_redisClient != null) {
        await _redisClient.close();
      }
    });
  }
  
  /// 设置 Redis 客户端
  void setRedisClient(RedisClient client) {
    _redisClient = client;
  }
  
  /// 获取所有缓存名称
  List<String> getCacheNames() {
    return _caches.keys.toList();
  }
  
  /// 获取速率限制器
  RateLimiter get rateLimiter => _rateLimiter;
  
  /// 启用/禁用安全功能
  bool get enableSecurity => _enableSecurity;

  /// 当前是否由 Redis 承载
  bool get isRedisBacked => _redisClient != null;
}
