/// SQL 片段校验工具。
///
/// Repository / GraphQL 适配器会把 `where`、`orderBy` 直接拼进 SQL，
/// 这类片段一旦来自请求参数就是注入点。这里的策略是「只允许占位符，
/// 不允许字面量」：
///
/// * `where` 只接受 `列名 运算符 ?` 形式，多个条件用 AND / OR 连接；
/// * `orderBy` 只接受列名 + 可选 ASC/DESC，逗号分隔；
/// * 表名、列名必须是合法标识符；
/// * 分号、注释、引号、反引号、反斜杠一律拒绝。
///
/// 这样即使调用方把请求参数拼进 `where`，也会在校验阶段直接抛错，
/// 而不是把注入内容带进数据库。
class SqlFragmentValidator {
  static final RegExp _identifier =
      RegExp(r'^[A-Za-z_][A-Za-z0-9_]*(\.[A-Za-z_][A-Za-z0-9_]*)?$');

  static final RegExp _term = RegExp(
    r'^\s*[A-Za-z_][A-Za-z0-9_.]*\s*'
    r'(=|!=|<>|>=|<=|>|<|LIKE|NOT\s+LIKE|IN|NOT\s+IN|IS\s+NULL|IS\s+NOT\s+NULL)'
    r'\s*(\?|\(\s*\?(?:\s*,\s*\?)*\s*\))?\s*$',
    caseSensitive: false,
  );

  static final RegExp _orderBy = RegExp(
    r'^\s*[A-Za-z_][A-Za-z0-9_.]*(\s+(ASC|DESC))?'
    r'(\s*,\s*[A-Za-z_][A-Za-z0-9_.]*(\s+(ASC|DESC))?)*\s*$',
    caseSensitive: false,
  );

  static final RegExp _dangerous = RegExp(
    r';\s*|--|/\*|\*/|\\|`|"|'
    r'\b(SELECT|UNION|DROP|ALTER|TRUNCATE|INSERT|UPDATE|DELETE|EXEC|EXECUTE|'
    r'SLEEP|BENCHMARK|LOAD_FILE|OUTFILE|INFORMATION_SCHEMA|ATTACH|PRAGMA|'
    r'GRANT|REVOKE)\b',
    caseSensitive: false,
  );

  /// 校验表名/列名等标识符
  static String requireIdentifier(String value, {String field = 'identifier'}) {
    if (value == null || !_identifier.hasMatch(value)) {
      throw ArgumentError('非法的 $field：$value');
    }
    return value;
  }

  /// 校验 WHERE 片段：只允许 `列 运算符 占位符` 组合，禁止字面量与 SQL 关键字
  static String requireSafeWhere(String where) {
    if (where == null || where.trim().isEmpty) {
      return where;
    }
    if (_dangerous.hasMatch(where)) {
      throw ArgumentError(
          'WHERE 片段只能使用参数占位符（?），不能包含字面量、引号、注释或多条语句：$where');
    }
    List<String> terms = where
        .split(RegExp(r'\s+(AND|OR)\s+', caseSensitive: false))
        .where((String part) => part.trim().isNotEmpty)
        .toList();
    for (String term in terms) {
      // 过滤掉 split 产生的 AND/OR 本身
      if (RegExp(r'^(AND|OR)$', caseSensitive: false).hasMatch(term.trim())) {
        continue;
      }
      if (!_term.hasMatch(term)) {
        throw ArgumentError(
            'WHERE 片段格式非法：每条条件必须是「列名 运算符 ?」，值通过 params 传入；收到：$term');
      }
    }
    return where;
  }

  /// 校验 ORDER BY 片段：只允许列名 + ASC/DESC
  static String requireSafeOrderBy(String orderBy) {
    if (orderBy == null || orderBy.trim().isEmpty) {
      return orderBy;
    }
    if (_dangerous.hasMatch(orderBy) || !_orderBy.hasMatch(orderBy)) {
      throw ArgumentError('ORDER BY 片段非法：只允许列名与 ASC/DESC，收到：$orderBy');
    }
    return orderBy;
  }
}