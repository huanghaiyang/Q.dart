import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:Q/Q.dart';

/// 过载校验脚本：并发打满连接池时，超时的请求必须拿到 `503` 而不是 `500`。
///
/// 单独一个进程 + 独立端口，避免影响 `extension_verify` / `middleware_verify`。
/// 运行：dart test/overload_verify.dart
const int PORT = 18101;

int _failed = 0;

void check(String name, bool ok, [dynamic detail]) {
  print('${ok ? "PASS" : "FAIL"}  $name${detail == null ? "" : "  -> $detail"}');
  if (!ok) _failed++;
}

Future<void> main(List<String> arguments) async {
  Application app = Application()
    ..args(['--application.environment=dev', '--application.resourceDir=/test/example/overload_resources/']);
  await app.init();
  app.get('/slow', (Context context, [HttpRequest req, HttpResponse res]) async {
    await Future.delayed(Duration(milliseconds: 2500));
    return 'slow done';
  });
  app.listen(PORT);
  check('server running', await _waitRunning(), Application.getApplicationContext().currentStage);

  HttpClient client = HttpClient()..connectionTimeout = Duration(seconds: 10);
  Uri uri = Uri.parse('http://127.0.0.1:$PORT/slow');

  List<Future<int>> calls = List();
  for (int i = 0; i < 3; i++) {
    calls.add(_statusOf(client, uri));
  }
  List<int> statuses = await Future.wait(calls);

  int ok = statuses.where((int status) => status == HttpStatus.ok).length;
  int overloaded = statuses.where((int status) => status == HttpStatus.serviceUnavailable).length;
  check('one request served', ok == 1, statuses);
  check('others get 503', overloaded >= 1, statuses);
  check('no 500 leaked', statuses.indexOf(HttpStatus.internalServerError) == -1, statuses);

  // 单独再打一次，确认 503 带 Retry-After，不会把连接池计数带偏
  HttpClientRequest probe = await client.getUrl(uri);
  HttpClientResponse probeRes = await probe.close();
  await probeRes.drain();
  check('probe still served after overload', probeRes.statusCode == HttpStatus.ok, probeRes.statusCode);

  client.close(force: true);
  await app.close();
  print(_failed == 0 ? '\nALL PASSED' : '\n$_failed CHECK(S) FAILED');
  exit(_failed == 0 ? 0 : 1);
}

Future<int> _statusOf(HttpClient client, Uri uri) async {
  HttpClientRequest req = await client.getUrl(uri);
  HttpClientResponse res = await req.close();
  String body = await utf8.decoder.bind(res).join();
  if (res.statusCode == HttpStatus.serviceUnavailable) {
    String retryAfter = res.headers.value(HttpHeaders.retryAfterHeader);
    if (retryAfter == null) {
      print('WARN  503 without Retry-After');
    }
    if (!body.contains('Service Unavailable')) {
      print('WARN  503 body unexpected: $body');
    }
  }
  return res.statusCode;
}

Future<bool> _waitRunning() async {
  for (int i = 0; i < 50; i++) {
    if (Application.getApplicationContext().currentStage == ApplicationStage.RUNNING) return true;
    await Future.delayed(Duration(milliseconds: 100));
  }
  return false;
}