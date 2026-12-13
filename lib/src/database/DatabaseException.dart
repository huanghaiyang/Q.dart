import 'dart:async';

/// 数据库相关错误。
///
/// 用于区分「配置 / 驱动 / 连接」层面的失败与 SQL 自身的语法或约束错误：
/// 前者抛出本异常，后者保留底层驱动异常（如 `SqliteException`）不做包装，
/// 以免调用方无法按 SQL 错误码分支处理。
class DatabaseException implements Exception {
  /// 人类可读的错误说明
  final String message;

  /// 底层驱动抛出的原始异常
  final dynamic cause;

  DatabaseException(this.message, {this.cause});

  @override
  String toString() {
    if (cause == null) {
      return 'DatabaseException: $message';
    }
    return 'DatabaseException: $message (cause: $cause)';
  }
}