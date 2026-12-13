/// 请求体超过 `server.maxRequestBodySize` 上限。
///
/// 与普通业务异常区分开，服务器会把它映射成 `413 Payload Too Large`，
/// 并带上 `Connection: close`，让客户端停止继续发送剩余字节。
class PayloadTooLargeException implements Exception {
  /// 允许的最大字节数。
  final int limit;

  /// 实际声明或已读取到的字节数。
  final int actual;

  PayloadTooLargeException({this.limit, this.actual});

  @override
  String toString() {
    return 'PayloadTooLargeException: request body ${actual ?? 'unknown'} bytes exceeds limit $limit bytes';
  }
}