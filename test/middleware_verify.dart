import 'dart:convert';
import 'dart:io';

import 'package:Q/Q.dart';

int _failed = 0;

const int PORT = 18100;

void check(String name, bool ok, [dynamic detail]) {
  print('${ok ? "PASS" : "FAIL"}  $name${detail == null ? "" : "  -> $detail"}');
  if (!ok) _failed++;
}

/// 限流中间件单独一个进程验证：限流是按 IP 计数的，
/// 和别的用例混在一个服务里会互相干扰。
Future<void> main(List<String> arguments) async {
  Directory resources = Directory('${Directory.current.path}/test');
  if (!resources.existsSync()) resources.createSync(recursive: true);

  Application app = Application()
    ..args(['--application.environment=dev', '--application.resourceDir=/example/resources/']);
  await app.init();
  app.use(RateLimitMiddleware(maxRequests: 2, windowSeconds: 60));
  int handlerCalls = 0;
  app.get('/limited', (Context context, [HttpRequest req, HttpResponse res]) async {
    handlerCalls++;
    return {'message': 'hit', 'calls': handlerCalls};
  });
  app.listen(PORT);

  for (int i = 0; i < 50; i++) {
    if (Application.getApplicationContext().currentStage == ApplicationStage.RUNNING) break;
    await Future.delayed(Duration(milliseconds: 100));
  }
  check('server running', Application.getApplicationContext().currentStage == ApplicationStage.RUNNING);

  HttpClient client = HttpClient();
  Uri uri(String path) => Uri.parse('http://127.0.0.1:$PORT$path');

  // 前两次放行
  HttpClientResponse first = await (await client.getUrl(uri('/limited'))).close();
  await first.drain();
  check('limit pass 1', first.statusCode == HttpStatus.ok, first.statusCode);
  check('rate limit headers', first.headers.value('X-RateLimit-Limit') == '2', first.headers.value('X-RateLimit-Limit'));
  check('rate limit remaining', first.headers.value('X-RateLimit-Remaining') == '1', first.headers.value('X-RateLimit-Remaining'));

  HttpClientResponse second = await (await client.getUrl(uri('/limited'))).close();
  await second.drain();
  check('limit pass 2', second.statusCode == HttpStatus.ok, second.statusCode);

  // 第三次被拦截
  HttpClientResponse third = await (await client.getUrl(uri('/limited'))).close();
  String thirdBody = await utf8.decoder.bind(third).join();
  check('rate limit 429', third.statusCode == HttpStatus.tooManyRequests, third.statusCode);
  check('rate limit json body', thirdBody.contains('Too Many Requests'), thirdBody);
  check('rate limit content type', third.headers.contentType?.mimeType == 'application/json', third.headers.contentType);
  check('rate limit retry-after', third.headers.value('retry-after') == '60', third.headers.value('retry-after'));
  check('rate limit remaining zero', third.headers.value('X-RateLimit-Remaining') == '0', third.headers.value('X-RateLimit-Remaining'));
  check('rate limit short circuit', handlerCalls == 2, handlerCalls);

  client.close(force: true);
  await app.close();
  print(_failed == 0 ? '\nALL PASSED' : '\n$_failed CHECK(S) FAILED');
  exit(_failed == 0 ? 0 : 1);
}