import 'dart:io';

import 'package:Q/src/websocket/WebSocketRegistry.dart';
import 'package:test/test.dart';

void main() {
  group('WebSocketEndpoint 路径匹配', () {
    test('精确匹配', () {
      WebSocketEndpoint endpoint = WebSocketEndpoint('/ws/echo', (WebSocket socket, HttpRequest request) async {});
      expect(endpoint.matches('/ws/echo'), isTrue);
      expect(endpoint.matches('/ws/echo/'), isFalse);
      expect(endpoint.matches('/ws'), isFalse);
    });

    test('前缀匹配以 /* 结尾', () {
      WebSocketEndpoint endpoint = WebSocketEndpoint('/ws/*', (WebSocket socket, HttpRequest request) async {});
      expect(endpoint.matches('/ws/a'), isTrue);
      expect(endpoint.matches('/ws/a/b'), isTrue);
      expect(endpoint.matches('/ws/'), isTrue);
      expect(endpoint.matches('/wsx/a'), isFalse);
      expect(endpoint.matches('/other'), isFalse);
    });

    test('空值安全', () {
      WebSocketEndpoint endpoint = WebSocketEndpoint(null, null);
      expect(endpoint.matches('/ws'), isFalse);
      expect(endpoint.matches(null), isFalse);
    });
  });

  group('WebSocketRegistry 注册', () {
    setUp(() => WebSocketRegistry.instance.clear());

    test('同路径重复注册以后者为准', () {
      WebSocketRegistry.instance.register('/ws', (WebSocket socket, HttpRequest request) async {});
      WebSocketRegistry.instance.register('/ws', (WebSocket socket, HttpRequest request) async {});
      expect(WebSocketRegistry.instance.endpoints.length, 1);
    });

    test('注册顺序决定匹配优先级', () {
      WebSocketRegistry.instance.register('/ws/echo', (WebSocket socket, HttpRequest request) async {});
      WebSocketRegistry.instance.register('/ws/*', (WebSocket socket, HttpRequest request) async {});
      expect(WebSocketRegistry.instance.match('/ws/echo').path, '/ws/echo');
      expect(WebSocketRegistry.instance.match('/ws/other').path, '/ws/*');
      expect(WebSocketRegistry.instance.match('/nothing'), isNull);
    });

    test('null 参数被忽略', () {
      WebSocketRegistry.instance.register(null, null);
      expect(WebSocketRegistry.instance.endpoints, isEmpty);
    });
  });
}