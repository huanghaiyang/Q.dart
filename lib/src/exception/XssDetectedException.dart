/// 请求体里检出 XSS 载荷。
///
/// 服务器把它映射成 `400 Bad Request`，并带上命中的字段路径，
/// 方便前端定位是哪个字段被判定为攻击载荷。
class XssDetectedException implements Exception {
  /// 命中的字段路径，例如 `profile.nickname` / `tags[0]`
  final String field;

  /// 命中的原始值（截断后）
  final String value;

  XssDetectedException({this.field, this.value});

  @override
  String toString() {
    return 'XssDetectedException: XSS payload detected in request body at "$field"';
  }
}