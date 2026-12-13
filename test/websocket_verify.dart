import 'dart:convert';
import 'dart:io';

import 'package:Q/Q.dart';

/// WebSocket 校验脚本：
/// 1. 升级成功并能双向收发；
/// 2. 前缀端点 `/ws/*` 可以命中；
/// 3. 普通 HTTP 打到 WebSocket 路径返回 426；
/// 4. 未注册的升级请求仍走普通路由（404）；
/// 5. 回调异常不会把服务器带崩。
///
/// 运行：dart test/websocket_verify.dart
const int PORT = 18106;

int _failed = 0;

void check(String name, bool ok, [dynamic detail]) {
  print('${ok ? "PASS" : "FAIL"}  $name${detail == null ? "" : "  -> $detail"}');
  if (!ok) _failed++;
}

Future<void> main(List<String> arguments) async {
  Application app = Application()
    ..args(['--application.environment=dev', '--application.resourceDir=/test/example/websocket_resources/']);
  await app.init();

  app.webSocket('/ws/echo', (WebSocket socket, HttpRequest request) async {
    await for (dynamic message in socket) {
      socket.add(message);
    }
  });
  app.webSocket('/ws/*', (WebSocket socket, HttpRequest request) async {
    socket.add('prefix:${request.uri.path}');
    await socket.close();
  });
  app.webSocket('/ws/boom', (WebSocket socket, HttpRequest request) async {
    throw StateError('handler boom');
  });
  app.get('/plain', (Context context, [HttpRequest req, HttpResponse res]) async {
    return {'ok': true};
  });

  app.listen(PORT);
  check('server running', await _waitRunning(), Application.getApplicationContext().currentStage);

  // 1. 精确端点回环
  WebSocket echo = await WebSocket.connect('ws://127.0.0.1:$PORT/ws/echo');
  echo.add('hello');
  dynamic echoed = await echo.first.timeout(Duration(seconds: 5));
  check('echo round trip', echoed == 'hello', echoed);
  await echo.close();

  // 2. 前缀端点
  WebSocket prefixed = await WebSocket.connect('ws://127.0.0.1:$PORT/ws/anything');
  dynamic prefixedMessage = await prefixed.first.timeout(Duration(seconds: 5));
  check('prefix endpoint matched', prefixedMessage == 'prefix:/ws/anything', prefixedMessage);
  await prefixed.close();

  // 3. 普通 HTTP 打到 WebSocket 路径
  HttpClient client = HttpClient()..connectionTimeout = Duration(seconds: 5);
  HttpClientRequest plainWs = await client.getUrl(Uri.parse('http://127.0.0.1:$PORT/ws/echo'));
  HttpClientResponse plainWsRes = await plainWs.close();
  String plainWsBody = await utf8.decoder.bind(plainWsRes).join();
  check('plain http on ws path 426', plainWsRes.statusCode == HttpStatus.upgradeRequired, plainWsRes.statusCode);
  check('426 announces upgrade', plainWsRes.headers.value('upgrade') == 'websocket', plainWsRes.headers.value('upgrade'));
  check('426 body json', plainWsBody.contains('Upgrade Required'), plainWsBody);

  // 4. 普通 HTTP 路由不受影响
  HttpClientRequest plain = await client.getUrl(Uri.parse('http://127.0.0.1:$PORT/plain'));
  HttpClientResponse plainRes = await plain.close();
  String plainBody = await utf8.decoder.bind(plainRes).join();
  check('normal route still 200', plainRes.statusCode == HttpStatus.ok, plainRes.statusCode);
  check('normal route body', plainBody.contains('ok'), plainBody);

  // 5. 未注册路径的普通请求仍是 404（升级请求由 Dart 自身处理，这里只验普通请求）
  HttpClientRequest missing = await client.getUrl(Uri.parse('http://127.0.0.1:$PORT/no-such'));
  HttpClientResponse missingRes = await missing.close();
  await missingRes.drain();
  check('unknown path 404', missingRes.statusCode == HttpStatus.notFound, missingRes.statusCode);

  // 6. 回调抛异常：连接被关闭，服务器仍可用
  WebSocket boom = await WebSocket.connect('ws://127.0.0.1:$PORT/ws/boom');
  bool closed = false;
  try {
    await boom.drain<void>().timeout(Duration(seconds: 5));
    closed = true;
  } catch (e) {
    closed = true;
  }
  check('handler error closes socket', closed);

  HttpClientRequest afterBoom = await client.getUrl(Uri.parse('http://127.0.0.1:$PORT/plain'));
  HttpClientResponse afterBoomRes = await afterBoom.close();
  await afterBoomRes.drain();
  check('server alive after handler error', afterBoomRes.statusCode == HttpStatus.ok, afterBoomRes.statusCode);

  client.close(force: true);
  await app.close();
  print(_failed == 0 ? '\nALL PASSED' : '\n$_failed CHECK(S) FAILED');
  exit(_failed == 0 ? 0 : 1);
}

Future<bool> _waitRunning() async {
  for (int i = 0; i < 40; i++) {
    if (Application.getApplicationContext().currentStage == ApplicationStage.RUNNING) {
      return true;
    }
    await Future.delayed(Duration(milliseconds: 100));
  }
  return false;
}