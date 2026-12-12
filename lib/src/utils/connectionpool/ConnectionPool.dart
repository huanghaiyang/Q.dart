import 'dart:async';
import 'dart:collection';

import 'package:Q/src/exception/ConnectionPoolTimeoutException.dart';

class ConnectionPool {
  // 最大并发连接数
  int _maxConcurrentConnections;
  
  // 连接超时时间
  Duration _connectionTimeout;
  
  // 可用连接队列
  final Queue<Connection> _availableConnections = Queue();
  
  // 正在使用的连接数
  int _inUseConnections = 0;
  
  // 等待连接的请求队列
  final Queue<Completer<Connection>> _waitQueue = Queue();
  
  // 连接池是否关闭
  bool _closed = false;
  
  // 统计信息
  int _totalConnectionsCreated = 0;
  int _totalConnectionsReleased = 0;
  int _totalConnectionsClosed = 0;
  
  ConnectionPool({
    int maxConcurrentConnections = 100,
    Duration connectionTimeout = const Duration(seconds: 30)
  }) : _maxConcurrentConnections = maxConcurrentConnections,
       _connectionTimeout = connectionTimeout;
  
  // 获取连接
  Future<Connection> acquire() async {
    if (_closed) {
      throw ConnectionPoolTimeoutException(timeout: _connectionTimeout, maxConcurrentConnections: _maxConcurrentConnections);
    }
    
    // 如果有可用连接，直接返回
    if (_availableConnections.isNotEmpty) {
      Connection connection = _availableConnections.removeFirst();
      // 检查连接是否有效
      if (connection.isValid) {
        _inUseConnections++;
        connection.markLeased();
        return connection;
      } else {
        // 连接无效，关闭后重新创建
        connection.close();
        _totalConnectionsClosed++;
        Connection newConnection = Connection(this);
        _totalConnectionsCreated++;
        _inUseConnections++;
        return newConnection;
      }
    }
    
    // 检查是否超过最大并发连接数
    if (_inUseConnections < _maxConcurrentConnections) {
      // 未超过最大并发连接数，创建新连接
      Connection connection = Connection(this);
      _totalConnectionsCreated++;
      _inUseConnections++;
      return connection;
    } else {
      // 超过最大并发连接数，等待可用连接；超时要能明确区分「容量不足」
      Completer<Connection> completer = Completer<Connection>();
      _waitQueue.add(completer);
      Timer timer = Timer(_connectionTimeout, () {
        if (completer.isCompleted) return;
        _waitQueue.remove(completer);
        completer.completeError(ConnectionPoolTimeoutException(
            timeout: _connectionTimeout, maxConcurrentConnections: _maxConcurrentConnections));
      });
      // 无论是被交接还是超时，都要把定时器收掉，否则会留下悬挂的 Timer
      return completer.future.whenComplete(() {
        timer.cancel();
      });
    }
  }
  
  // 释放连接
  void release(Connection connection) {
    if (connection == null) return;
    if (_inUseConnections > 0) {
      _inUseConnections--;
    }
    _totalConnectionsReleased++;

    if (_closed) {
      connection.close();
      _totalConnectionsClosed++;
      return;
    }
    
    // 检查连接是否有效
    if (!connection.isValid) {
      // 连接无效，直接关闭
      connection.close();
      _totalConnectionsClosed++;
      return;
    }

    connection.markIdle();
    
    // 如果有等待的请求，直接把连接交接给它（交接后仍处于占用状态，计数要补回来）
    while (_waitQueue.isNotEmpty) {
      Completer<Connection> completer = _waitQueue.removeFirst();
      if (completer.isCompleted) continue;
      _inUseConnections++;
      connection.markLeased();
      try {
        completer.complete(connection);
        return;
      } catch (e) {
        // 极少数情况下 completer 已不可用，退回可用队列
        _inUseConnections--;
        break;
      }
    }
    // 否则，将连接放回可用队列
    _availableConnections.add(connection);
  }
  
  // 关闭连接池
  Future<void> close() async {
    _closed = true;
    
    // 拒绝所有等待的请求
    while (_waitQueue.isNotEmpty) {
      Completer<Connection> completer = _waitQueue.removeFirst();
      if (completer.isCompleted) continue;
      completer.completeError(ConnectionPoolTimeoutException(
          timeout: _connectionTimeout, maxConcurrentConnections: _maxConcurrentConnections));
    }
    
    // 关闭所有可用连接
    while (_availableConnections.isNotEmpty) {
      Connection connection = _availableConnections.removeFirst();
      connection.close();
      _totalConnectionsClosed++;
    }
  }
  
  // 获取连接池状态
  Map<String, dynamic> getStatus() {
    return {
      'maxConcurrentConnections': _maxConcurrentConnections,
      'inUseConnections': _inUseConnections,
      'availableConnections': _availableConnections.length,
      'waitQueueLength': _waitQueue.length,
      'closed': _closed,
      'totalConnectionsCreated': _totalConnectionsCreated,
      'totalConnectionsReleased': _totalConnectionsReleased,
      'totalConnectionsClosed': _totalConnectionsClosed
    };
  }
  
  // 获取连接超时时间
  Duration get connectionTimeout {
    return _connectionTimeout;
  }
  
  // 获取最大并发连接数
  int get maxConcurrentConnections {
    return _maxConcurrentConnections;
  }
}

class Connection {
  // 连接所属的连接池
  final ConnectionPool pool;
  
  // 连接创建时间
  final DateTime createdAt;

  // 最近一次被归还的时间；空闲过久的连接会被判为不可用
  DateTime _idleSince;
  
  // 连接是否关闭
  bool _closed = false;
  
  Connection(this.pool)
    : createdAt = DateTime.now(),
      _idleSince = DateTime.now();
  
  // 关闭连接
  void close() {
    _closed = true;
  }

  // 标记为借出
  void markLeased() {
    _idleSince = null;
  }

  // 标记为空闲
  void markIdle() {
    _idleSince = DateTime.now();
  }
  
  // 检查连接是否有效
  //
  // 注意：不能拿「连接池等待超时」当作连接寿命——那是请求排队时长，
  // 用它判断会让高频复用的连接每隔几十秒就被当成废连接丢弃。
  bool get isValid {
    if (_closed) return false;
    if (_idleSince == null) return true;
    // 空闲超过等待超时的两倍就认为对端可能已经断开，回收重建
    return DateTime.now().difference(_idleSince) < pool._connectionTimeout * 2;
  }
  
  // 释放连接
  void release() {
    if (!_closed) {
      pool.release(this);
    }
  }
}
