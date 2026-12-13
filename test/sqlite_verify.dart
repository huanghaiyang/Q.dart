import 'dart:io';

import 'package:Q/src/database/DatabaseException.dart';
import 'package:Q/src/database/SqliteConnection.dart';

/// SQLite 连接运行时验证：内存库 + 文件库 + 事务 + 参数绑定 + 错误处理。
///
/// 运行：dart test/sqlite_verify.dart
/// 依赖 sqlite3 原生库（Windows 需 sqlite3.dll 可被加载）。
Future<void> main(List<String> arguments) async {
  int failed = 0;
  void check(String name, bool ok, [dynamic detail]) {
    print('${ok ? "PASS" : "FAIL"}  $name${detail == null ? "" : "  -> $detail"}');
    if (!ok) failed++;
  }

  SqliteConnection connection = SqliteConnection();
  check('default path is memory', connection.connectionInfo['databasePath'] == ':memory:', connection.connectionInfo);

  try {
    int created = await connection.execute('''
      CREATE TABLE users (
        id INTEGER PRIMARY KEY AUTOINCREMENT,
        name TEXT NOT NULL,
        age INTEGER
      )
    ''');
    check('create table returns affected rows', created == 0, created);

    int inserted = await connection.insert('INSERT INTO users (name, age) VALUES (?, ?)', params: ['alice', 30]);
    check('insert returns rowid', inserted == 1, inserted);

    int updated = await connection.execute('UPDATE users SET age = ? WHERE name = ?', params: [31, 'alice']);
    check('execute returns updated rows', updated == 1, updated);

    int noop = await connection.execute('UPDATE users SET age = ? WHERE name = ?', params: [31, 'nobody']);
    check('execute returns 0 when nothing matched', noop == 0, noop);

    List<Map<String, dynamic>> rows = await connection.query('SELECT id, name, age FROM users');
    check('query returns rows', rows.length == 1, rows);
    check('query column values', rows.isNotEmpty && rows.first['name'] == 'alice' && rows.first['age'] == 31, rows);
    check('query keeps column order', rows.isNotEmpty && rows.first.keys.join(',') == 'id,name,age', rows.isEmpty ? null : rows.first.keys.toList());

    List<Map<String, dynamic>> filtered =
        await connection.query('SELECT name FROM users WHERE age >= ?', params: [18]);
    check('parameter binding', filtered.length == 1 && filtered.first['name'] == 'alice', filtered);

    await connection.beginTransaction();
    check('inTransaction true after begin', connection.inTransaction);
    await connection.insert('INSERT INTO users (name, age) VALUES (?, ?)', params: ['bob', 20]);
    await connection.rollback();
    check('inTransaction false after rollback', !connection.inTransaction);
    List<Map<String, dynamic>> afterRollback = await connection.query('SELECT name FROM users');
    check('rollback discards insert', afterRollback.length == 1 && afterRollback.first['name'] == 'alice', afterRollback);

    await connection.beginTransaction();
    await connection.insert('INSERT INTO users (name, age) VALUES (?, ?)', params: ['carol', 25]);
    await connection.commit();
    List<Map<String, dynamic>> afterCommit = await connection.query('SELECT name FROM users ORDER BY id');
    check('commit persists insert', afterCommit.length == 2, afterCommit.map((r) => r['name']).toList());

    bool nestedRejected = false;
    await connection.beginTransaction();
    try {
      await connection.beginTransaction();
    } on StateError {
      nestedRejected = true;
    }
    check('nested transaction rejected', nestedRejected);
    await connection.rollback();

    bool commitWithoutTx = false;
    try {
      await connection.commit();
    } on StateError {
      commitWithoutTx = true;
    }
    check('commit without transaction rejected', commitWithoutTx);

    bool badSqlSurfaced = false;
    try {
      await connection.query('SELECT * FROM missing_table');
    } catch (e) {
      badSqlSurfaced = e.toString().toLowerCase().contains('no such table');
    }
    check('sql error surfaces driver exception', badSqlSurfaced);

    bool notNullEnforced = false;
    try {
      await connection.insert('INSERT INTO users (age) VALUES (?)', params: [1]);
    } catch (e) {
      notNullEnforced = e.toString().toUpperCase().contains('NOT NULL');
    }
    check('NOT NULL constraint enforced', notNullEnforced);

    // 外键默认开启：插入违反外键的行必须失败
    await connection.execute('CREATE TABLE posts (id INTEGER PRIMARY KEY, user_id INTEGER REFERENCES users(id))');
    bool fkEnforced = false;
    try {
      await connection.insert('INSERT INTO posts (user_id) VALUES (?)', params: [999]);
    } catch (e) {
      fkEnforced = e.toString().toUpperCase().contains('FOREIGN KEY');
    }
    check('foreign keys enabled by default', fkEnforced);

    int blobOk = 0;
    await connection.execute('CREATE TABLE blobs (id INTEGER PRIMARY KEY, payload BLOB)');
    await connection.insert('INSERT INTO blobs (payload) VALUES (?)', params: [[1, 2, 3]]);
    List<Map<String, dynamic>> blobRows = await connection.query('SELECT payload FROM blobs');
    if (blobRows.isNotEmpty) {
      final payload = blobRows.first['payload'];
      blobOk = payload is List ? payload.length : -1;
    }
    check('blob round trip', blobOk == 3, blobOk);

    check('isOpen true', connection.isOpen);
    await connection.close();
    check('closed', !connection.isOpen);

    // 关闭后再次使用应自动重新打开（内存库会重新变为空库）
    List<Map<String, dynamic>> reopened = await connection.query('SELECT COUNT(*) AS c FROM sqlite_master');
    check('reopen after close', reopened.first['c'] != null, reopened);
    await connection.close();
  } catch (e, s) {
    print('FAIL  unexpected exception -> $e');
    print(s);
    failed++;
  }

  // 文件库：临时目录落在项目内，避免写入 C 盘
  Directory tmp = Directory('test/.tmp_sqlite');
  if (!tmp.existsSync()) {
    tmp.createSync(recursive: true);
  }
  String path = '${tmp.path}/q_test.db';
  if (File(path).existsSync()) {
    File(path).deleteSync();
  }

  SqliteConnection fileConnection = SqliteConnection(databasePath: path);
  try {
    await fileConnection.execute('CREATE TABLE t (id INTEGER PRIMARY KEY, v TEXT)');
    await fileConnection.insert('INSERT INTO t (v) VALUES (?)', params: ['x']);
    await fileConnection.close();
    check('file db created', File(path).existsSync(), path);

    SqliteConnection reopenedFile = SqliteConnection(databasePath: path);
    List<Map<String, dynamic>> rows = await reopenedFile.query('SELECT v FROM t');
    check('file db persists', rows.length == 1 && rows.first['v'] == 'x', rows);
    check('file db keeps isolation', (await reopenedFile.query('SELECT COUNT(*) AS c FROM sqlite_master')).first['c'] == 1);
    await reopenedFile.close();
    File(path).deleteSync();
  } catch (e, s) {
    print('FAIL  file db -> $e');
    print(s);
    failed++;
  }

  // 目录自动创建
  String nested = 'test/.tmp_sqlite/nested/dir/q.db';
  SqliteConnection nestedConnection = SqliteConnection(databasePath: nested);
  try {
    List<Map<String, dynamic>> result = await nestedConnection.query('SELECT 1 AS one');
    check('creates missing parent directories', result.first['one'] == 1, nested);
    await nestedConnection.close();
    File(nested).deleteSync();
  } catch (e, s) {
    print('FAIL  nested dir -> $e');
    print(s);
    failed++;
  }

  // 打开失败应给出可排查的 DatabaseException，而不是裸 ArgumentError
  bool dbException = false;
  try {
    SqliteConnection bad = SqliteConnection(databasePath: 'Z:/definitely-not-a-drive/q.db');
    await bad.query('SELECT 1');
  } on DatabaseException catch (e) {
    dbException = e.message.contains('SQLite');
  } catch (e) {
    print('      unexpected error type: $e');
  }
  check('open failure becomes DatabaseException', dbException);

  print(failed == 0 ? '\nALL PASSED' : '\n$failed CHECK(S) FAILED');
  exit(failed == 0 ? 0 : 1);
}