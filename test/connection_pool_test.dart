import 'dart:async';

import 'package:Q/src/exception/ConnectionPoolTimeoutException.dart';
import 'package:Q/src/utils/connectionpool/ConnectionPool.dart';
import 'package:test/test.dart';

void main() {
  group('ConnectionPool', () {
    test('saturated pool times out with a dedicated exception', () async {
      ConnectionPool pool = ConnectionPool(maxConcurrentConnections: 1, connectionTimeout: Duration(milliseconds: 80));
      Connection first = await pool.acquire();
      expect(first, isNotNull);
      expect(pool.getStatus()['inUseConnections'], 1);

      await expectLater(pool.acquire(), throwsA(isA<ConnectionPoolTimeoutException>()));
      // 超时的等待者不能把占用计数带偏
      expect(pool.getStatus()['inUseConnections'], 1);
      expect(pool.getStatus()['waitQueueLength'], 0);

      pool.release(first);
      expect(pool.getStatus()['inUseConnections'], 0);
      expect(pool.getStatus()['availableConnections'], 1);
    });

    test('released connection is handed to waiter without losing the slot', () async {
      ConnectionPool pool = ConnectionPool(maxConcurrentConnections: 1, connectionTimeout: Duration(seconds: 5));
      Connection first = await pool.acquire();
      Future<Connection> waiter = pool.acquire();
      await Future.delayed(Duration(milliseconds: 30));

      pool.release(first);
      Connection second = await waiter;
      expect(identical(second, first), isTrue);
      expect(pool.getStatus()['waitQueueLength'], 0);
      expect(pool.getStatus()['inUseConnections'], 1);

      pool.release(second);
      expect(pool.getStatus()['inUseConnections'], 0);
    });

    test('idle connections stay reusable within the idle window', () async {
      ConnectionPool pool = ConnectionPool(maxConcurrentConnections: 1, connectionTimeout: Duration(seconds: 5));
      Connection first = await pool.acquire();
      pool.release(first);
      expect(first.isValid, isTrue);
      Connection second = await pool.acquire();
      expect(identical(second, first), isTrue, reason: '刚归还的连接不应该被误判为失效');
    });

    test('closed pool rejects pending waiters', () async {
      ConnectionPool pool = ConnectionPool(maxConcurrentConnections: 1, connectionTimeout: Duration(seconds: 5));
      Connection first = await pool.acquire();
      Future<Connection> waiter = pool.acquire();
      unawaited(pool.close());
      await expectLater(waiter, throwsA(isA<ConnectionPoolTimeoutException>()));
      pool.release(first);
    });
  });
}