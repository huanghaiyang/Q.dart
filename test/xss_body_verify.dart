import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:Q/Q.dart';

/// 请求体 XSS 过滤端到端校验：
/// 1. JSON 体里的 `<script>` / `onerror=` 被 400 拒绝，并返回命中字段；
/// 2. 嵌套对象与数组元素也能定位到具体路径；
/// 3. 正常 JSON（含 `one = 1` 这类文本）不被误杀，且能正常反序列化；
/// 4. 不在 `protectedContentTypes` 内的 text/plain 不参与过滤；
/// 5. query 参数层面的拦截仍然有效。
///
/// 运行：dart test/xss_body_verify.dart
const int PORT = 18111;

int _failed = 0;

void check(String name, bool ok, [dynamic detail]) {
  print('${ok ? "PASS" : "FAIL"}  $name${detail == null ? "" : "  -> $detail"}');
  if (!ok) _failed++;
}

Future<bool> _waitRunning({int timeoutSeconds = 10}) async {
  DateTime deadline = DateTime.now().add(Duration(seconds: timeoutSeconds));
  while (DateTime.now().isBefore(deadline)) {
    if (Application.getApplicationContext().currentStage == ApplicationStage.RUNNING) {
      return true;
    }
    await Future.delayed(Duration(milliseconds: 50));
  }
  return false;
}

Future<Map<String, dynamic>> _postJson(HttpClient client, String path, dynamic payload) async {
  HttpClientRequest request = await client.postUrl(Uri.parse('http://127.0.0.1:$PORT$path'));
  request.headers.contentType = ContentType.json;
  request.write(jsonEncode(payload));
  HttpClientResponse response = await request.close();
  String body = await utf8.decoder.bind(response).join();
  return {'status': response.statusCode, 'body': body};
}

Future<Map<String, dynamic>> _postText(HttpClient client, String path, String payload) async {
  HttpClientRequest request = await client.postUrl(Uri.parse('http://127.0.0.1:$PORT$path'));
  request.headers.contentType = ContentType('text', 'plain', charset: 'utf-8');
  request.write(payload);
  HttpClientResponse response = await request.close();
  String body = await utf8.decoder.bind(response).join();
  return {'status': response.statusCode, 'body': body};
}

Future<void> main(List<String> arguments) async {
  Application app = Application()
    ..args(['--application.environment=dev', '--application.resourceDir=/test/example/xss_resources/']);
  await app.init();

  app.post('/echo', (Context context, [HttpRequest req, HttpResponse res]) async {
    return {'body': context.request.data};
  });

  app.listen(PORT);
  check('server running', await _waitRunning(), Application.getApplicationContext().currentStage);

  HttpClient client = HttpClient()..connectionTimeout = Duration(seconds: 5);

  Map<String, dynamic> attack = await _postJson(client, '/echo', {'name': '<script>alert(1)</script>'});
  check('script in body rejected', attack['status'] == 400, attack['status']);
  check('rejection names the field', attack['body'].contains('"field":"name"'), attack['body']);
  check('rejection marks reason', attack['body'].contains('xss_payload_detected'), attack['body']);

  Map<String, dynamic> handler = await _postJson(client, '/echo', {
    'profile': {'bio': '<img src=x onerror=alert(1)>'}
  });
  check('nested field rejected with dot path', handler['status'] == 400 && handler['body'].contains('profile.bio'),
      '${handler['status']} ${handler['body']}');

  Map<String, dynamic> inList = await _postJson(client, '/echo', {
    'tags': ['ok', '<iframe src=x>']
  });
  check('list element rejected with index path', inList['status'] == 400 && inList['body'].contains('tags[1]'),
      '${inList['status']} ${inList['body']}');

  Map<String, dynamic> normal = await _postJson(client, '/echo', {
    'name': 'alice',
    'note': 'one = 1',
    'flag': 'only = true',
    'tags': ['a', 'b'],
    'count': 3,
  });
  check('normal payload accepted', normal['status'] == 200, '${normal['status']} ${normal['body']}');
  check('normal payload body intact', normal['body'].contains('one = 1') && normal['body'].contains('alice'),
      normal['body']);
  check('normal payload keeps numbers', normal['body'].contains('"count":3'), normal['body']);

  Map<String, dynamic> textPlain = await _postText(client, '/echo', '<script>alert(1)</script>');
  check('text/plain not filtered (not in protected list)', textPlain['status'] == 200, textPlain['status']);

  // query 参数层拦截仍在
  HttpClientRequest queryRequest =
      await client.getUrl(Uri.parse('http://127.0.0.1:$PORT/echo?q=%3Cscript%3Ealert(1)%3C%2Fscript%3E'));
  HttpClientResponse queryResponse = await queryRequest.close();
  String queryBody = await utf8.decoder.bind(queryResponse).join();
  check('query xss rejected', queryResponse.statusCode == 400, '${queryResponse.statusCode} $queryBody');

  client.close(force: true);
  await app.close(drainTimeout: Duration(seconds: 2));

  print(_failed == 0 ? '\nALL PASSED' : '\n$_failed CHECK(S) FAILED');
  exit(_failed == 0 ? 0 : 1);
}