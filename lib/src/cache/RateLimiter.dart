import 'dart:async';
import 'package:synchronized/synchronized.dart';

/// 速率限制器
class RateLimiter {
  final Map<String, List<DateTime>> _requests = {};
  final Lock _lock = Lock();
  final int maxRequests;
  final Duration window;

  /// 计数表容量上限。key 可能来自请求头等客户端可控输入，
  /// 不设上限时攻击者可用海量不同 key 撑爆内存。
  final int maxKeys;

  RateLimiter({
    this.maxRequests = 100,
    this.window = const Duration(minutes: 1),
    this.maxKeys = 10000,
  });

  /// 确保计数表不会无限增长：先清过期项，仍满则按插入顺序淘汰最旧的 key。
  void _ensureCapacity(DateTime now) {
    if (_requests.length < maxKeys) return;
    _requests.removeWhere((String key, List<DateTime> times) {
      return times.isEmpty || now.difference(times.last) > window;
    });
    while (_requests.length >= maxKeys) {
      _requests.remove(_requests.keys.first);
    }
  }

  /// 检查是否允许请求
  Future<bool> allow(String key) async {
    return _lock.synchronized(() {
      final now = DateTime.now();
      if (!_requests.containsKey(key)) {
        _ensureCapacity(now);
      }
      final requests = _requests[key] ?? <DateTime>[];
      
      // 清理过期请求
      requests.removeWhere((time) => now.difference(time) > window);
      
      if (requests.length < maxRequests) {
        requests.add(now);
        _requests[key] = requests;
        return true;
      }
      
      return false;
    });
  }
  
  /// 重置指定键的速率限制
  Future<void> reset(String key) async {
    return _lock.synchronized(() {
      _requests.remove(key);
    });
  }
  
  /// 清空所有速率限制
  Future<void> clear() async {
    return _lock.synchronized(() {
      _requests.clear();
    });
  }
  
  /// 获取当前请求数
  Future<int> getRequestCount(String key) async {
    return _lock.synchronized(() {
      final now = DateTime.now();
      final requests = _requests[key];
      if (requests == null) return 0;

      // 清理过期请求
      requests.removeWhere((time) => now.difference(time) > window);
      if (requests.isEmpty) {
        _requests.remove(key);
      }

      return requests.length;
    });
  }
}
