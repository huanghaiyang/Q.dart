import 'dart:convert';
import 'dart:io';

import 'package:Q/Q.dart';

/// 参数校验校验脚本：
/// 1. 校验失败的字段返回 400 + `errors` 明细，不是 500；
/// 2. 同一字段只报第一条错误（不刷重叠提示）；
/// 3. 校验通过后业务正常执行；
/// 4. `Validator.errorsOrNull()` 可用于自行组织响应。
///
/// 运行：dart test/validation_verify.dart
const int PORT = 18105;

int _failed = 0;

void check(String name, bool ok, [dynamic detail]) {
  print('${ok ? "PASS" : "FAIL"}  $name${detail == null ? "" : "  -> $detail"}');
  if (!ok) _failed++;
}

Future<void> main(List<String> arguments) async {
  Application app = Application()
    ..args(['--application.environment=dev', '--application.resourceDir=/test/example/validation_resources/']);
  await app.init();

  app.post('/users', (Context context, [HttpRequest req, HttpResponse res]) async {
    Map body = context.request.data ?? {};
    Validator validator = Validator();
    validator.check('name', body['name']).required().minLength(2).maxLength(10);
    validator.check('age', body['age']).required().integer().range(1, 150);
    validator.check('email', body['email']).required().email();
    validator.check('role', body['role']).required().oneOf(['admin', 'user']);
    validator.throwIfInvalid();
    return {'created': true, 'name': body['name']};
  });

  app.post('/manual', (Context context, [HttpRequest req, HttpResponse res]) async {
    Map body = context.request.data ?? {};
    Validator validator = Validator();
    validator.check('count', body['count']).required().integer().range(1, 5);
    Map<String, List<String>> errors = validator.errorsOrNull();
    if (errors != null) {
      context.response.statusCode = 422;
      return {'ok': false, 'errors': errors};
    }
    return {'ok': true};
  });

  app.listen(PORT);
  check('server running', await _waitRunning(), Application.getApplicationContext().currentStage);

  HttpClient client = HttpClient()..connectionTimeout = Duration(seconds: 5);

  // 1. 全空：每个字段都应报错，且 400
  _Resp empty = await _post(client, '/users', {});
  check('empty body 400', empty.status == 400, empty.status);
  Map emptyJson = jsonDecode(empty.body);
  check('errors has all fields',
      emptyJson['errors'] != null &&
          emptyJson['errors']['name'] != null &&
          emptyJson['errors']['age'] != null &&
          emptyJson['errors']['email'] != null &&
          emptyJson['errors']['role'] != null,
      emptyJson['errors']);
  check('error message is field level', emptyJson['errors']['name'][0] == '不能为空', emptyJson['errors']['name']);

  // 2. 单个字段多条规则只报第一条
  _Resp shortName = await _post(client, '/users', {'name': 'a', 'age': 20, 'email': 'a@b.com', 'role': 'user'});
  Map shortJson = jsonDecode(shortName.body);
  check('short name 400', shortName.status == 400, shortName.status);
  check('only first rule reported', shortJson['errors']['name'].length == 1, shortJson['errors']['name']);

  // 3. 类型与区间
  _Resp badAge = await _post(client, '/users', {'name': 'aa', 'age': 'abc', 'email': 'a@b.com', 'role': 'user'});
  Map badAgeJson = jsonDecode(badAge.body);
  check('non-integer age rejected', badAge.status == 400 && badAgeJson['errors']['age'][0] == '必须是整数',
      badAgeJson['errors']);

  _Resp rangeAge = await _post(client, '/users', {'name': 'aa', 'age': '999', 'email': 'a@b.com', 'role': 'user'});
  Map rangeJson = jsonDecode(rangeAge.body);
  check('out-of-range age rejected', rangeAge.status == 400 && rangeJson['errors']['age'][0].contains('1 到 150'),
      rangeJson['errors']);

  // 4. 数字字符串按整数接受
  _Resp stringAge = await _post(client, '/users', {'name': 'aa', 'age': '30', 'email': 'a@b.com', 'role': 'user'});
  check('numeric string accepted', stringAge.status == 200, '${stringAge.status} ${stringAge.body}');

  // 5. 邮箱与枚举
  _Resp badEmail = await _post(client, '/users', {'name': 'aa', 'age': 20, 'email': 'not-an-email', 'role': 'user'});
  Map badEmailJson = jsonDecode(badEmail.body);
  check('bad email rejected', badEmail.status == 400 && badEmailJson['errors']['email'][0].contains('邮箱'),
      badEmailJson['errors']);

  _Resp badRole = await _post(client, '/users', {'name': 'aa', 'age': 20, 'email': 'a@b.com', 'role': 'root'});
  Map badRoleJson = jsonDecode(badRole.body);
  check('bad enum rejected', badRole.status == 400 && badRoleJson['errors']['role'][0].contains('admin'),
      badRoleJson['errors']);

  // 6. 正常请求
  _Resp ok = await _post(client, '/users', {'name': 'alice', 'age': 30, 'email': 'alice@example.com', 'role': 'admin'});
  Map okJson = jsonDecode(ok.body);
  check('valid payload 200', ok.status == 200, '${ok.status} ${ok.body}');
  check('valid payload executed', okJson['created'] == true && okJson['name'] == 'alice', okJson);

  // 7. errorsOrNull 自行处理：返回 422
  _Resp manual = await _post(client, '/manual', {'count': 9});
  Map manualJson = jsonDecode(manual.body);
  check('manual validation 422', manual.status == 422, manual.status);
  check('manual errors present', manualJson['errors'] != null && manualJson['errors']['count'] != null, manualJson);

  client.close(force: true);
  await app.close();
  print(_failed == 0 ? '\nALL PASSED' : '\n$_failed CHECK(S) FAILED');
  exit(_failed == 0 ? 0 : 1);
}

class _Resp {
  final int status;
  final String body;

  _Resp(this.status, this.body);
}

Future<_Resp> _post(HttpClient client, String path, Map payload) async {
  HttpClientRequest req = await client.postUrl(Uri.parse('http://127.0.0.1:$PORT$path'));
  req.headers.contentType = ContentType.json;
  req.write(jsonEncode(payload));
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