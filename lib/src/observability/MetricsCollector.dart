/// 进程内请求指标收集器
///
/// 只做聚合计数，不保存原始样本；够用于 `/metrics` 暴露请求量、错误率、
/// 平均/最大延迟和在途请求数。
///
/// 路径统计有基数上限：`/users/123` 这类动态路径每个 id 都会产生一个 key，
/// 不设上限就是一条内存泄漏（长跑服务里 `_pathCounts` 会无限增长）。
/// 超过 [maxTrackedPaths] 后新路径统一计入 [otherPathsBucket]。
class MetricsCollector {
  static final MetricsCollector instance = MetricsCollector._();

  /// 默认最多跟踪多少个不同路径
  static const int defaultMaxTrackedPaths = 200;

  /// 超出基数上限后的归并桶
  static const String otherPathsBucket = '__other__';

  MetricsCollector._({int maxTrackedPaths = defaultMaxTrackedPaths})
      : _maxTrackedPaths = maxTrackedPaths;

  /// 测试用：构造独立实例
  factory MetricsCollector.withLimit(int maxTrackedPaths) =>
      MetricsCollector._(maxTrackedPaths: maxTrackedPaths);

  DateTime _startedAt;
  int _totalRequests = 0;
  int _activeRequests = 0;
  int _clientErrors = 0;
  int _serverErrors = 0;
  int _totalLatencyMicros = 0;
  int _maxLatencyMicros = 0;
  final Map<String, int> _statusCounts = <String, int>{};
  final Map<String, int> _pathCounts = <String, int>{};
  final int _maxTrackedPaths;

  /// 超限路径被归并的次数（用于解释 `__other__` 的计数）
  int _overflowPaths = 0;

  int get maxTrackedPaths => _maxTrackedPaths;

  int get trackedPathCount => _pathCounts.length;

  int get overflowPathCount => _overflowPaths;

  DateTime get startedAt => _startedAt;

  int get totalRequests => _totalRequests;

  int get activeRequests => _activeRequests;

  void begin() {
    _startedAt ??= DateTime.now();
    _totalRequests++;
    _activeRequests++;
  }

  void end(int statusCode, Duration elapsed) {
    if (_activeRequests > 0) {
      _activeRequests--;
    }
    int code = statusCode == null ? 0 : statusCode;
    String bucket = '${code ~/ 100}xx';
    _statusCounts[bucket] = (_statusCounts[bucket] ?? 0) + 1;
    if (code >= 500) {
      _serverErrors++;
    } else if (code >= 400) {
      _clientErrors++;
    }
    int micros = elapsed == null ? 0 : elapsed.inMicroseconds;
    _totalLatencyMicros += micros;
    if (micros > _maxLatencyMicros) {
      _maxLatencyMicros = micros;
    }
  }

  void recordPath(String path) {
    if (path == null || path.isEmpty) {
      return;
    }
    if (_pathCounts.containsKey(path)) {
      _pathCounts[path] = _pathCounts[path] + 1;
      return;
    }
    if (_pathCounts.length >= _maxTrackedPaths) {
      _overflowPaths++;
      _pathCounts[otherPathsBucket] = (_pathCounts[otherPathsBucket] ?? 0) + 1;
      return;
    }
    _pathCounts[path] = 1;
  }

  Map<String, dynamic> snapshot({int topPaths = 10}) {
    int avg = _totalRequests == 0 ? 0 : _totalLatencyMicros ~/ _totalRequests;
    List<MapEntry<String, int>> paths = _pathCounts.entries.toList()
      ..sort((a, b) => b.value.compareTo(a.value));
    Map<String, int> top = <String, int>{};
    for (MapEntry<String, int> entry in paths.take(topPaths)) {
      top[entry.key] = entry.value;
    }
    return <String, dynamic>{
      'uptimeSeconds': _startedAt == null ? 0 : DateTime.now().difference(_startedAt).inSeconds,
      'requests': {
        'total': _totalRequests,
        'active': _activeRequests,
        'clientErrors': _clientErrors,
        'serverErrors': _serverErrors,
        'byStatusClass': Map<String, int>.from(_statusCounts),
      },
      'latencyMicros': {
        'average': avg,
        'max': _maxLatencyMicros,
      },
      'topPaths': top,
      'pathCardinality': {
        'tracked': _pathCounts.length,
        'limit': _maxTrackedPaths,
        'overflowed': _overflowPaths,
      },
    };
  }

  void reset() {
    _startedAt = null;
    _totalRequests = 0;
    _activeRequests = 0;
    _clientErrors = 0;
    _serverErrors = 0;
    _totalLatencyMicros = 0;
    _maxLatencyMicros = 0;
    _overflowPaths = 0;
    _statusCounts.clear();
    _pathCounts.clear();
  }
}