import 'dart:io';

import 'package:Q/src/database/DatabaseException.dart';
import 'package:Q/src/database/SqliteConnection.dart';
import 'package:test/test.dart';

/// SQLite 连接单元测试（真实调用原生库）。
///
/// 运行前提：sqlite3 原生库可加载（Windows 需要 sqlite3.dll）。
void main() {
  group('SqliteConnection 基本能力', () {
    SqliteConnection connection;

    setUp(() async {
      connection = SqliteConnection();
      await connection.execute('CREATE TABLE users (id INTEGER PRIMARY KEY AUTOINCREMENT, name TEXT NOT NULL, age INTEGER)');
    });

    tearDown(() async {
      await connection.close();
    });

    test('默认使用内存库', () {
      expect(connection.connectionInfo['databasePath'], ':memory:');
      expect(connection.connectionInfo['type'], 'SQLite');
    });

    test('insert 返回自增主键', () async {
      expect(await connection.insert('INSERT INTO users (name, age) VALUES (?, ?)', params: ['a', 1]), 1);
      expect(await connection.insert('INSERT INTO users (name, age) VALUES (?, ?)', params: ['b', 2]), 2);
    });

    test('execute 返回受影响行数', () async {
      await connection.insert('INSERT INTO users (name, age) VALUES (?, ?)', params: ['a', 1]);
      expect(await connection.execute('UPDATE users SET age = ? WHERE name = ?', params: [9, 'a']), 1);
      expect(await connection.execute('UPDATE users SET age = ? WHERE name = ?', params: [9, 'missing']), 0);
    });

    test('query 返回列名到值的 Map 且保持列顺序', () async {
      await connection.insert('INSERT INTO users (name, age) VALUES (?, ?)', params: ['a', 1]);
      List<Map<String, dynamic>> rows = await connection.query('SELECT id, name, age FROM users');
      expect(rows.length, 1);
      expect(rows.first.keys.toList(), ['id', 'name', 'age']);
      expect(rows.first['name'], 'a');
    });

    test('参数绑定避免注入并支持多种类型', () async {
      await connection.insert('INSERT INTO users (name, age) VALUES (?, ?)', params: ["a' OR '1'='1", 3]);
      List<Map<String, dynamic>> rows = await connection.query('SELECT name FROM users WHERE age = ?', params: [3]);
      expect(rows.length, 1);
      expect(rows.first['name'], "a' OR '1'='1");
    });

    test('BLOB 列可往返', () async {
      await connection.execute('CREATE TABLE blobs (id INTEGER PRIMARY KEY, payload BLOB)');
      await connection.insert('INSERT INTO blobs (payload) VALUES (?)', params: [[1, 2, 3, 4]]);
      List<Map<String, dynamic>> rows = await connection.query('SELECT payload FROM blobs');
      expect(rows.first['payload'], isA<List>());
      expect((rows.first['payload'] as List).length, 4);
    });
  });

  group('SqliteConnection 事务', () {
    SqliteConnection connection;

    setUp(() async {
      connection = SqliteConnection();
      await connection.execute('CREATE TABLE t (id INTEGER PRIMARY KEY, v TEXT)');
    });

    tearDown(() async {
      await connection.close();
    });

    test('回滚后数据不可见', () async {
      await connection.beginTransaction();
      await connection.insert('INSERT INTO t (v) VALUES (?)', params: ['x']);
      await connection.rollback();
      expect((await connection.query('SELECT COUNT(*) AS c FROM t')).first['c'], 0);
      expect(connection.inTransaction, isFalse);
    });

    test('提交后数据可见', () async {
      await connection.beginTransaction();
      await connection.insert('INSERT INTO t (v) VALUES (?)', params: ['x']);
      await connection.commit();
      expect((await connection.query('SELECT COUNT(*) AS c FROM t')).first['c'], 1);
      expect(connection.inTransaction, isFalse);
    });

    test('拒绝嵌套事务', () async {
      await connection.beginTransaction();
      expect(() => connection.beginTransaction(), throwsStateError);
      await connection.rollback();
    });

    test('无事务时 commit/rollback 抛错而不是静默失败', () async {
      expect(() => connection.commit(), throwsStateError);
      expect(() => connection.rollback(), throwsStateError);
    });
  });

  group('SqliteConnection 约束与错误', () {
    test('外键约束默认开启', () async {
      SqliteConnection connection = SqliteConnection();
      await connection.execute('CREATE TABLE parent (id INTEGER PRIMARY KEY)');
      await connection.execute('CREATE TABLE child (id INTEGER PRIMARY KEY, pid INTEGER REFERENCES parent(id))');
      expect(() => connection.insert('INSERT INTO child (pid) VALUES (?)', params: [999]), throwsA(anything));
      await connection.close();
    });

    test('关闭后自动重开', () async {
      SqliteConnection connection = SqliteConnection();
      await connection.execute('CREATE TABLE t (id INTEGER PRIMARY KEY)');
      await connection.close();
      expect(connection.isOpen, isFalse);
      List<Map<String, dynamic>> rows = await connection.query('SELECT COUNT(*) AS c FROM sqlite_master');
      expect(connection.isOpen, isTrue);
      expect(rows.first['c'], 0);
      await connection.close();
    });

    test('SQL 错误保留驱动异常（不吞成空结果）', () async {
      SqliteConnection connection = SqliteConnection();
      expect(() => connection.query('SELECT * FROM nope'), throwsA(anything));
      await connection.close();
    });

    test('目录不存在时自动创建', () async {
      String path = 'test/.tmp_sqlite/unit/deep/q.db';
      Directory tmp = Directory('test/.tmp_sqlite/unit');
      if (tmp.existsSync()) {
        tmp.deleteSync(recursive: true);
      }
      SqliteConnection connection = SqliteConnection(databasePath: path);
      await connection.execute('CREATE TABLE t (id INTEGER PRIMARY KEY)');
      await connection.close();
      expect(File(path).existsSync(), isTrue);
      File(path).deleteSync();
    });

    test('无法打开的路径抛 DatabaseException', () async {
      SqliteConnection connection = SqliteConnection(databasePath: 'Z:/q-not-a-drive/x.db');
      expect(() => connection.query('SELECT 1'), throwsA(isA<DatabaseException>()));
    });
  });
}