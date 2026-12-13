import 'dart:convert';
import 'dart:io';

import 'package:Q/Q.dart';

/// 可观测性与优雅停机校验：
/// 1. `/health` 返回状态、运行时长与自定义探针结果；
/// 2. `/metrics` 统计请求数、状态码分桶与延迟；
/// 3. 停机时在途请求仍能拿到完整响应，关闭动作会等它们结束；
/// 4. 停机后再发请求得到 503 而不是被挂住。
///
/// 运行：dart test/observability_verify.dart
const int PORT = 18104;

int _failed = 0;

void check(String name, bool ok, [dynamic detail]) {
  print('${ok ? "PASS" : "FAIL"}  $name${detail == null ? "" : "  -> $detail"}');
  if (!ok) _failed++;
}

Future<void> main(List<String> arguments) async {
  Application app = Application()
    ..args(['--application.environment=dev', '--application.resourceDir=/test/example/observability_resources/']);
  await app.init();

  int probeCalls = 0;
  app.enableObservability(checks: {
    'alwaysUp': () async => true,
    'counter': () async {
      probeCalls++;
      return true;
    },
  });
  app.get('/slow', (Context context, [HttpRequest req, HttpResponse res]) async {
    await Future.delayed(Duration(milliseconds: 600));
    return '{"slow":true}';
  });
  app.get('/ok', (Context context, [HttpRequest req, HttpResponse res]) async {
    return '{"ok":true}';
  });

  app.listen(PORT);
  check('server running', await _waitRunning(), Application.getApplicationContext().currentStage);

  HttpClient client = HttpClient()..connectionTimeout = Duration(seconds: 5);

  // 1. health
  _Resp health = await _get(client, '/health');
  Map healthJson = jsonDecode(health.body);
  check('health 200', health.status == 200, health.status);
  check('health status UP', healthJson['status'] == 'UP', healthJson['status']);
  check('health has checks', healthJson['checks'] != null && healthJson['checks']['alwaysUp'] == 'UP', healthJson['checks']);
  check('health probe executed', probeCalls >= 1, probeCalls);

  // 2. 制造一些请求，便于看指标
  await _get(client, '/ok');
  await _get(client, '/nope');
  await _get(client, '/nope');

  _Resp metrics = await _get(client, '/metrics');
  Map snapshot = jsonDecode(metrics.body);
  check('metrics 200', metrics.status == 200, metrics.status);
  check('metrics counts total', snapshot['requests']['total'] >= 4, snapshot['requests']['total']);
  check('metrics counts 4xx', snapshot['requests']['clientErrors'] >= 2, snapshot['requests']['clientErrors']);
  check('metrics has 2xx bucket', snapshot['requests']['byStatusClass']['2xx'] >= 2, snapshot['requests']['byStatusClass']);
  check('metrics latency recorded', snapshot['latencyMicros']['average'] >= 0 && snapshot['latencyMicros']['max'] > 0,
      snapshot['latencyMicros']);
  check('metrics path ranking', snapshot['topPaths'] != null && snapshot['topPaths'].length > 0, snapshot['topPaths']);

  // 3. 优雅停机：慢请求进行中关闭应用，慢请求仍应拿到 200
  Stopwatch stopwatch = Stopwatch()..start();
  Future<_Resp> slowFuture = _get(client, '/slow');
  await Future.delayed(Duration(milliseconds: 100));
  Future<dynamic> closeFuture = app.close(drainTimeout: Duration(seconds: 5));
  _Resp slow = await slowFuture;
  stopwatch.stop();
  check('in-flight request survives shutdown', slow.status == 200, slow.status);
  check('in-flight body intact', slow.body.contains('slow'), slow.body);
  check('shutdown waited for in-flight', stopwatch.elapsedMilliseconds >= 500, stopwatch.elapsedMilliseconds);

  await closeFuture;
  check('stage stopped', Application.getApplicationContext().currentStage == ApplicationStage.STOPPED,
      Application.getApplicationContext().currentStage);

  // 4. 停机后新请求拿不到伪造的成功响应（连接被拒或 503）
  bool refusedOr503 = false;
  try {
    _Resp after = await _get(client, '/ok');
    refusedOr503 = after.status == 503;
  } on SocketException {
    refusedOr503 = true;
  } on HttpException {
    refusedOr503 = true;
  }
  check('post-shutdown request rejected', refusedOr503);

  client.close(force: true);
  print(_failed == 0 ? '\nALL PASSED' : '\n$_failed CHECK(S) FAILED');
  exit(_failed == 0 ? 0 : 1);
}

class _Resp {
  final int status;
  final String body;

  _Resp(this.status, this.body);
}

Future<_Resp> _get(HttpClient client, String path) async {
  HttpClientRequest req = await client.getUrl(Uri.parse('http://127.0.0.1:$PORT$path'));
  HttpClientResponse res = await req.close();
  String body = await utf8.decoder.bind(res).join();
  return _Resp(res.statusCode, body);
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