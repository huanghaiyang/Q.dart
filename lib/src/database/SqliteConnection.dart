import 'dart:async';
import 'dart:io';

import 'package:sqlite3/sqlite3.dart';

import 'DatabaseConnection.dart';
import 'DatabaseException.dart';

/// SQLite 数据库连接实现。
///
/// 说明：
/// * `:memory:` 为内存库，每次 [close] 后数据清空；文件库路径不存在时会自动创建。
/// * 所有操作按调用顺序同步执行（sqlite3 为同步 FFI API），因此同一个实例
///   不应被多个 isolate 共享。
/// * 事务不支持嵌套，重复 [beginTransaction] 会抛 [StateError]，
///   未开启事务时 [commit] / [rollback] 同样抛错，避免静默失败。
class SqliteConnection implements DatabaseConnection {
  /// 数据库文件路径，`:memory:` 表示内存库
  final String databasePath;

  /// 打开连接时是否开启外键约束（SQLite 默认关闭）
  final bool enableForeignKeys;

  /// 锁等待超时，避免并发写入直接抛 `database is locked`
  final Duration busyTimeout;

  dynamic _db;
  bool _inTransaction = false;

  SqliteConnection({
    String databasePath,
    this.enableForeignKeys = true,
    Duration busyTimeout = const Duration(seconds: 5),
  })  : databasePath = databasePath ?? ':memory:',
        busyTimeout = busyTimeout;

  @override
  Future<List<Map<String, dynamic>>> query(String sql, {List<dynamic> params}) async {
    final db = _open();
    final results = db.select(sql, params ?? []);
    // 逐行转换而不是 map().toList()：驱动返回的 ResultSet 在弱类型上下文里
    // 容易退化成 List<dynamic>，与声明返回类型不符（运行期类型错误）。
    final rows = <Map<String, dynamic>>[];
    for (final row in results) {
      rows.add(_convertRowToMap(row));
    }
    return rows;
  }

  @override
  Future<int> execute(String sql, {List<dynamic> params}) async {
    final db = _open();
    db.execute(sql, params ?? []);
    // 1.x 驱动提供的是 getUpdatedRows() 方法，不是 updatedRows 属性
    return db.getUpdatedRows();
  }

  @override
  Future<int> insert(String sql, {List<dynamic> params}) async {
    final db = _open();
    db.execute(sql, params ?? []);
    return db.lastInsertRowId;
  }

  @override
  Future<void> beginTransaction() async {
    if (_inTransaction) {
      throw StateError('SqliteConnection 不支持嵌套事务，当前已有未结束的事务');
    }
    final db = _open();
    db.execute('BEGIN TRANSACTION');
    _inTransaction = true;
  }

  @override
  Future<void> commit() async {
    if (!_inTransaction) {
      throw StateError('当前没有活动事务，无法提交');
    }
    final db = _open();
    try {
      db.execute('COMMIT');
    } finally {
      _inTransaction = false;
    }
  }

  @override
  Future<void> rollback() async {
    if (!_inTransaction) {
      throw StateError('当前没有活动事务，无法回滚');
    }
    final db = _open();
    try {
      db.execute('ROLLBACK');
    } finally {
      _inTransaction = false;
    }
  }

  @override
  Future<void> close() async {
    final db = _db;
    _db = null;
    _inTransaction = false;
    if (db != null) {
      db.dispose();
    }
  }

  @override
  bool get isOpen => _db != null;

  /// 是否处于未结束的事务中
  bool get inTransaction => _inTransaction;

  @override
  Map<String, dynamic> get connectionInfo {
    return {
      'type': 'SQLite',
      'databasePath': databasePath,
      'open': isOpen,
      'inTransaction': _inTransaction,
      'foreignKeys': enableForeignKeys,
    };
  }

  /// 打开（或复用）数据库句柄。
  ///
  /// 原生库缺失是部署阶段最常见的问题（Windows 需要 `sqlite3.dll`，
  /// Linux 需要 `libsqlite3.so`），这里把它转换成带排查指引的
  /// [DatabaseException]，而不是抛出难以理解的 `ArgumentError`。
  dynamic _open() {
    final existing = _db;
    if (existing != null) {
      return existing;
    }

    final bool isMemory = databasePath == ':memory:';
    if (!isMemory) {
      try {
        final parent = File(databasePath).parent;
        if (!parent.existsSync()) {
          parent.createSync(recursive: true);
        }
      } catch (e) {
        throw DatabaseException(
          'SQLite 数据库目录不可用：$databasePath（请检查路径所在磁盘与权限）',
          cause: e,
        );
      }
    }

    dynamic db;
    try {
      db = sqlite3.open(databasePath);
    } catch (e) {
      throw DatabaseException(
        '打开 SQLite 数据库失败：$databasePath。'
        '请确认 sqlite3 原生库可用（Windows: sqlite3.dll 位于 PATH 或可执行文件目录；'
        'Linux: 安装 libsqlite3；macOS: 系统自带）',
        cause: e,
      );
    }

    try {
      final int timeoutMs = busyTimeout == null ? 0 : busyTimeout.inMilliseconds;
      if (timeoutMs > 0) {
        db.execute('PRAGMA busy_timeout = $timeoutMs');
      }
      if (enableForeignKeys) {
        db.execute('PRAGMA foreign_keys = ON');
      }
    } catch (e) {
      db.dispose();
      throw DatabaseException('初始化 SQLite 连接参数失败：$databasePath', cause: e);
    }

    _db = db;
    return db;
  }

  /// 将 SQLite 行转换为 Map。
  ///
  /// `sqlite3` 1.x 的 `Row` 实现了 `Map<String, dynamic>`，没有 `columnCount`
  /// / `columnName(i)` 这类旧式游标接口，直接按 key 读取即可支持重名列
  /// （重名列取最后一列，与驱动自身的 `operator []` 行为一致）。
  Map<String, dynamic> _convertRowToMap(dynamic row) {
    final Map<String, dynamic> result = {};
    for (final key in row.keys) {
      result[key as String] = row[key];
    }
    return result;
  }
}