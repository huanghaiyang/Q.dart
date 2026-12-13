import 'dart:async';

import 'package:Q/src/database/DatabaseConnection.dart';
import 'package:Q/src/database/DatabaseConnectionPool.dart';
import 'package:Q/src/database/Migration.dart';
import 'package:Q/src/database/MigrationRunner.dart';
import 'package:test/test.dart';

/// 记录所有 SQL 的假连接
class _RecordingConnection implements DatabaseConnection {
  final List<String> statements = <String>[];
  bool _sqliteMasterAvailable;

  _RecordingConnection({bool sqliteMasterAvailable = true})
      : _sqliteMasterAvailable = sqliteMasterAvailable;

  @override
  Future<List<Map<String, dynamic>>> query(String sql, {List<dynamic> params}) async {
    statements.add(sql);
    if (sql.contains('sqlite_master')) {
      if (!_sqliteMasterAvailable) {
        throw StateError('no such table: sqlite_master');
      }
      return <Map<String, dynamic>>[];
    }
    return <Map<String, dynamic>>[];
  }

  @override
  Future<int> execute(String sql, {List<dynamic> params}) async {
    statements.add(sql);
    return 1;
  }

  @override
  Future<int> insert(String sql, {List<dynamic> params}) async {
    statements.add(sql);
    return 1;
  }

  @override
  Future<void> beginTransaction() async {}

  @override
  Future<void> commit() async {}

  @override
  Future<void> rollback() async {}

  @override
  Future<void> close() async {}

  @override
  bool get isOpen => true;

  @override
  Map<String, dynamic> get connectionInfo => <String, dynamic>{'type': 'fake'};
}

/// 事务连接和普通连接分开记录的假池子
class _FakePool implements DatabaseConnectionPool {
  final _RecordingConnection poolConnection;
  final _RecordingConnection txConnection;
  int transactionCount = 0;
  bool rolledBack = false;

  _FakePool({bool sqliteMasterAvailable = true})
      : poolConnection = _RecordingConnection(sqliteMasterAvailable: sqliteMasterAvailable),
        txConnection = _RecordingConnection();

  @override
  Future<DatabaseConnection> getConnection() async => poolConnection;

  @override
  Future<void> releaseConnection(DatabaseConnection connection) async {}

  @override
  Future<List<Map<String, dynamic>>> query(String sql, {List<dynamic> params}) {
    return poolConnection.query(sql, params: params);
  }

  @override
  Future<int> execute(String sql, {List<dynamic> params}) {
    return poolConnection.execute(sql, params: params);
  }

  @override
  Future<int> insert(String sql, {List<dynamic> params}) {
    return poolConnection.insert(sql, params: params);
  }

  @override
  Future<T> transaction<T>(Future<T> Function(DatabaseConnection connection) callback) async {
    transactionCount++;
    try {
      return await callback(txConnection);
    } catch (e) {
      rolledBack = true;
      rethrow;
    }
  }

  @override
  Future<void> close() async {}

  @override
  Map<String, dynamic> get poolStatus => <String, dynamic>{'type': 'fake'};

  @override
  DatabasePoolConfig get config => DatabasePoolConfig(maxConnections: 1, minConnections: 0);
}

class _CreateTableMigration extends Migration {
  final String tableName;

  _CreateTableMigration(this.tableName) : super(version: 1, description: 'create $tableName');

  @override
  Future<void> up(DatabaseConnectionPool connectionPool) async {
    await connectionPool.execute('CREATE TABLE $tableName (id INTEGER PRIMARY KEY)');
  }

  @override
  Future<void> down(DatabaseConnectionPool connectionPool) async {
    await connectionPool.execute('DROP TABLE $tableName');
  }
}

class _FailingMigration extends Migration {
  _FailingMigration() : super(version: 1, description: 'fail');

  @override
  Future<void> up(DatabaseConnectionPool connectionPool) async {
    await connectionPool.execute('CREATE TABLE broken (id INTEGER PRIMARY KEY)');
    throw StateError('migration failed');
  }

  @override
  Future<void> down(DatabaseConnectionPool connectionPool) async {}
}

void main() {
  group('MigrationRunner 事务连接', () {
    test('迁移语句必须走事务连接，而不是连接池里的其它连接', () async {
      _FakePool pool = _FakePool();
      MigrationRunner runner = MigrationRunner(
        connectionPool: pool,
        migrations: <Migration>[_CreateTableMigration('orders')],
      );

      await runner.run();

      expect(pool.transactionCount, 1);
      // 建表语句落在事务连接上
      expect(pool.txConnection.statements.any((String sql) => sql.contains('CREATE TABLE orders')), isTrue);
      // 连接池自身的连接不应执行迁移语句
      expect(pool.poolConnection.statements.any((String sql) => sql.contains('CREATE TABLE orders')), isFalse);
      // 版本记录仍然由 runner 写回
      expect(pool.poolConnection.statements.any((String sql) => sql.contains('INSERT INTO schema_migrations')), isTrue);
    });

    test('迁移失败时事务被回滚', () async {
      _FakePool pool = _FakePool();
      MigrationRunner runner = MigrationRunner(
        connectionPool: pool,
        migrations: <Migration>[_FailingMigration()],
      );

      await expectLater(runner.run(), throwsA(isA<StateError>()));
      expect(pool.rolledBack, isTrue);
    });

    test('非 SQLite 环境回退到 SELECT 1 探测迁移表', () async {
      _FakePool pool = _FakePool(sqliteMasterAvailable: false);
      MigrationRunner runner = MigrationRunner(
        connectionPool: pool,
        migrations: <Migration>[_CreateTableMigration('orders')],
      );

      await runner.run();

      // sqlite_master 查询失败后必须尝试可移植的探测语句
      expect(pool.poolConnection.statements.any((String sql) => sql.startsWith('SELECT 1 FROM schema_migrations')), isTrue);
      // 表已存在时不应重复建表
      expect(pool.poolConnection.statements.any((String sql) => sql.contains('CREATE TABLE schema_migrations')), isFalse);
    });

    test('迁移表名非法时直接拒绝，避免拼接注入', () async {
      _FakePool pool = _FakePool();
      MigrationRunner runner = MigrationRunner(
        connectionPool: pool,
        migrations: <Migration>[],
        config: MigrationRunnerConfig(migrationTable: 'schema_migrations; DROP TABLE users'),
      );

      await expectLater(runner.run(), throwsA(isA<ArgumentError>()));
    });
  });
}