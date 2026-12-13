/// 进程内请求指标收集器
///
/// 只做聚合计数，不保存原始样本，内存占用恒定；够用于 `/metrics` 暴露
/// 请求量、错误率、平均/最大延迟和在途请求数。
class MetricsCollector {
  static final MetricsCollector instance = MetricsCollector._();

  MetricsCollector._();

  DateTime _startedAt;
  int _totalRequests = 0;
  int _activeRequests = 0;
  int _clientErrors = 0;
  int _serverErrors = 0;
  int _totalLatencyMicros = 0;
  int _maxLatencyMicros = 0;
  final Map<String, int> _statusCounts = <String, int>{};
  final Map<String, int> _pathCounts = <String, int>{};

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
    _pathCounts[path] = (_pathCounts[path] ?? 0) + 1;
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
    _statusCounts.clear();
    _pathCounts.clear();
  }
}