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
/// - 升级前会在服务器入口先执行拦截器链（认证/权限等），拒绝时不会升级；
/// - 升级时校验 `Origin`：未显式配置 [allowedOrigins] 时要求同源，避免跨站 WebSocket 劫持；
/// - 连接生命周期由业务回调负责，回调异常只关闭该连接。
class WebSocketRegistry {
  static final WebSocketRegistry instance = WebSocketRegistry._();

  WebSocketRegistry._();

  final List<WebSocketEndpoint> _endpoints = <WebSocketEndpoint>[];

  /// 允许的 Origin 白名单。为空表示只允许同源；
  /// 配置 `*` 表示允许任意来源（不推荐，浏览器场景下等于放弃 CSWSH 防护）。
  List<String> allowedOrigins = <String>[];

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
    if (!isOriginAllowed(request)) {
      HttpResponse response = request.response;
      response.statusCode = HttpStatus.forbidden;
      response.headers.contentType = ContentType.json;
      response.write('{"status":403,"error":"Forbidden","message":"Cross-origin WebSocket is not allowed"}');
      await response.close();
      return true;
    }
    WebSocket socket;
    try {
      socket = await WebSocketTransformer.upgrade(request);
    } catch (e) {
      return true;
    }
    // 不 await 回调：长连接会一直挂着，交给业务回调自行管理生命周期
    Future.sync(() => endpoint.handler(socket, request)).catchError((dynamic error, StackTrace stack) async {
      try {
        await socket.close(WebSocketStatus.internalServerError, 'handler error');
      } catch (e) {
        // 连接可能已断开
      }
    });
    return true;
  }

  /// 校验握手请求的 `Origin`：
  /// - 没有 Origin（非浏览器客户端）放行；
  /// - 配置了白名单则必须命中；
  /// - 未配置白名单时要求 Origin 的 host 与 `Host` 头一致（同源）。
  bool isOriginAllowed(HttpRequest request) {
    String origin = request.headers.value('origin');
    if (origin == null || origin.isEmpty) {
      return true;
    }
    Uri originUri = Uri.tryParse(origin);
    if (originUri == null || originUri.host.isEmpty) {
      return false;
    }
    String normalizedOrigin = origin.toLowerCase();
    if (allowedOrigins != null && allowedOrigins.isNotEmpty) {
      return allowedOrigins.any((String allowed) {
        String rule = allowed == null ? '' : allowed.toLowerCase();
        return rule == '*' || rule == normalizedOrigin;
      });
    }
    String hostHeader = request.headers.value(HttpHeaders.hostHeader);
    if (hostHeader == null || hostHeader.isEmpty) {
      return false;
    }
    String hostName = hostHeader;
    int colonIndex = hostHeader.lastIndexOf(':');
    if (colonIndex > 0 && !hostHeader.contains(']')) {
      hostName = hostHeader.substring(0, colonIndex);
    }
    return originUri.host.toLowerCase() == hostName.toLowerCase();
  }
}
