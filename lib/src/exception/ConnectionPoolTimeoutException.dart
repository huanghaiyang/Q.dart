/// 连接池耗尽且等待超时。
///
/// 与业务异常区分开，是为了让服务器能把「容量不足」映射成 `503`
/// 而不是笼统的 `500`——前者对客户端和网关都是有意义的可重试信号。
class ConnectionPoolTimeoutException implements Exception {
  /// 等待连接的时长。
  final Duration timeout;

  /// 连接池允许的最大并发数。
  final int maxConcurrentConnections;

  ConnectionPoolTimeoutException({this.timeout, this.maxConcurrentConnections});

  @override
  String toString() {
    String timeoutText = timeout == null ? 'unknown' : '${timeout.inMilliseconds}ms';
    return 'ConnectionPoolTimeoutException: no connection available within $timeoutText'
        '${maxConcurrentConnections == null ? '' : ' (maxConcurrentConnections=$maxConcurrentConnections)'}';
  }
}