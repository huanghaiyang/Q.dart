import 'dart:io';

/// WebSocket 连接回调
typedef WebSocketConnectHandler = Future<void> Function(WebSocket socket, HttpRequest request);

/// 一条 WebSocket 端点配置
class WebSocketEndpoint {
  final String path;
  final WebSocketConnectHandler handler;

  WebSocketEndpoint(this.path, this.handler);

  /// 支持 `/ws` 精确匹配与 `/ws/*` 前缀匹配
  bool matches(String requestPath) {
    if (path == null || requestPath == null) {
      return false;
    }
    if (path.endsWith('/*')) {
      String prefix = path.substring(0, path.length - 1);
      return requestPath.startsWith(prefix);
    }
    return path == requestPath;
  }
}

/// WebSocket 端点注册表
///
/// ```dart
/// app.webSocket('/ws/echo', (WebSocket socket, HttpRequest request) async {
///   await for (dynamic message in socket) {
///     socket.add(message);
///   }
/// });
/// ```
///
/// 约定：
/// - 只处理 `Upgrade: websocket` 的请求，普通 HTTP 请求打到同一路径返回 `426 Upgrade Required`；
/// - 升级成功后该请求不再进入拦截器/中间件/路由，连接生命周期由业务回调负责；
/// - 回调抛出的异常会关闭连接并打印，不影响服务器其它请求。
class WebSocketRegistry {
  static final WebSocketRegistry instance = WebSocketRegistry._();

  WebSocketRegistry._();

  final List<WebSocketEndpoint> _endpoints = <WebSocketEndpoint>[];

  List<WebSocketEndpoint> get endpoints => List.unmodifiable(_endpoints);

  void register(String path, WebSocketConnectHandler handler) {
    if (path == null || handler == null) {
      return;
    }
    _endpoints.removeWhere((WebSocketEndpoint endpoint) => endpoint.path == path);
    _endpoints.add(WebSocketEndpoint(path, handler));
  }

  WebSocketEndpoint match(String requestPath) {
    for (WebSocketEndpoint endpoint in _endpoints) {
      if (endpoint.matches(requestPath)) {
        return endpoint;
      }
    }
    return null;
  }

  void clear() => _endpoints.clear();

  /// 命中端点时消费请求（升级或返回 426），返回 true；未命中返回 false
  Future<bool> handle(HttpRequest request) async {
    WebSocketEndpoint endpoint = match(request.uri.path);
    if (endpoint == null) {
      return false;
    }
    if (!WebSocketTransformer.isUpgradeRequest(request)) {
      HttpResponse response = request.response;
      response.statusCode = HttpStatus.upgradeRequired;
      response.headers.contentType = ContentType.json;
      response.headers.set(HttpHeaders.upgradeHeader, 'websocket');
      response.write('{"status":426,"error":"Upgrade Required","message":"WebSocket endpoint"}');
      await response.close();
      return true;
    }
    WebSocket socket;
    try {
      socket = await WebSocketTransformer.upgrade(request);
    } catch (e) {
      print('WebSocket upgrade failed: $e');
      return true;
    }
    // 不 await 回调：长连接会一直挂着，交给业务回调自行管理生命周期
    Future.sync(() => endpoint.handler(socket, request)).catchError((dynamic error, StackTrace stack) async {
      print('WebSocket handler error: $error');
      print('Stack trace: $stack');
      try {
        await socket.close(WebSocketStatus.internalServerError, 'handler error');
      } catch (e) {
        // 连接可能已断开
      }
    });
    return true;
  }
}