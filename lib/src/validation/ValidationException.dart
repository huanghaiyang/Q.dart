/// 参数校验失败异常
///
/// 由框架统一映射为 `400 Bad Request`（不会落到 500）：
/// `{"status":400,"error":"Bad Request","errors":{"name":["不能为空"]}}`
class ValidationException implements Exception {
  final Map<String, List<String>> errors;

  ValidationException(this.errors);

  /// 单字段快捷构造
  factory ValidationException.field(String field, String message) {
    return ValidationException(<String, List<String>>{
      field: <String>[message],
    });
  }

  @override
  String toString() => 'ValidationException: $errors';
}