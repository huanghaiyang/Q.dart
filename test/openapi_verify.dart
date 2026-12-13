import 'dart:convert';
import 'dart:io';

import 'package:Q/Q.dart';

/// OpenAPI 生成校验：
/// 1. `/openapi.json` 返回 3.0.3 文档；
/// 2. 路径参数 `:id` 转成 `{id}` 并落到 `parameters`；
/// 3. 同一路径的多个方法合并到同一个 pathItem；
/// 4. `info` 可定制，`servers` 可追加。
///
/// 运行：dart test/openapi_verify.dart
const int PORT = 18107;

int _failed = 0;

void check(String name, bool ok, [dynamic detail]) {
  print('${ok ? "PASS" : "FAIL"}  $name${detail == null ? "" : "  -> $detail"}');
  if (!ok) _failed++;
}

Future<void> main(List<String> arguments) async {
  Application app = Application()
    ..args(['--application.environment=dev', '--application.resourceDir=/test/example/openapi_resources/']);
  await app.init();

  app.get('/users', (Context context, [HttpRequest req, HttpResponse res]) async {
    return <String>['a'];
  });
  app.get('/users/:id', (Context context, [HttpRequest req, HttpResponse res]) async {
    return {'id': 1};
  });
  app.delete('/users/:id', (Context context, [HttpRequest req, HttpResponse res]) async {
    return {'deleted': true};
  });
  app.post('/users/:id/posts/:postId', (Context context, [HttpRequest req, HttpResponse res]) async {
    return {'ok': true};
  });
  app.enableOpenApi(info: {
    'title': 'Q.dart API',
    'version': '2.3.4',
    'description': 'demo',
  }, servers: [
    {'url': 'https://api.example.com', 'description': 'prod'}
  ]);

  app.listen(PORT);
  check('server running', await _waitRunning(), Application.getApplicationContext().currentStage);

  HttpClient client = HttpClient()..connectionTimeout = Duration(seconds: 5);
  HttpClientRequest req = await client.getUrl(Uri.parse('http://127.0.0.1:$PORT/openapi.json'));
  HttpClientResponse res = await req.close();
  String body = await utf8.decoder.bind(res).join();
  check('openapi 200', res.statusCode == 200, res.statusCode);

  Map doc = jsonDecode(body);
  check('openapi version', doc['openapi'] == '3.0.3', doc['openapi']);
  check('info title', doc['info']['title'] == 'Q.dart API', doc['info']);
  check('info version', doc['info']['version'] == '2.3.4', doc['info']);
  check('servers appended', doc['servers'] != null && doc['servers'][0]['url'] == 'https://api.example.com', doc['servers']);

  Map paths = doc['paths'];
  check('collection path present', paths['/users'] != null && paths['/users']['get'] != null, paths.keys.toList());
  check('path variable normalized', paths['/users/{id}'] != null, paths.keys.toList());
  check('same path merged', paths['/users/{id}']['get'] != null && paths['/users/{id}']['delete'] != null,
      paths['/users/{id}']?.keys.toList());

  Map detail = paths['/users/{id}']['get'];
  check('path parameter listed', detail['parameters'] != null && detail['parameters'][0]['name'] == 'id', detail['parameters']);
  check('parameter required', detail['parameters'][0]['required'] == true, detail['parameters']);
  check('parameter in path', detail['parameters'][0]['in'] == 'path', detail['parameters']);

  Map multi = paths['/users/{id}/posts/{postId}']['post'];
  check('multi path params', multi['parameters'].length == 2, multi['parameters']);
  check('operationId generated', multi['operationId'] != null && multi['operationId'].startsWith('post'), multi['operationId']);
  check('responses present', multi['responses']['200'] != null, multi['responses']);

  // 空路径与通配路径的转换规则
  check('normalize keeps wildcard', OpenApiGenerator.normalizePath('/ws/*') == '/ws/*', OpenApiGenerator.normalizePath('/ws/*'));
  check('normalize prepends slash', OpenApiGenerator.normalizePath('users/:id') == '/users/{id}',
      OpenApiGenerator.normalizePath('users/:id'));
  check('param names extracted', OpenApiGenerator.pathParameterNames('/a/:x/b/:y/:x').join(',') == 'x,y',
      OpenApiGenerator.pathParameterNames('/a/:x/b/:y/:x'));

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