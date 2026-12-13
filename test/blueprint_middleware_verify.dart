import 'dart:convert';
import 'dart:io';

import 'package:Q/Q.dart';

/// 路由分组中间件校验：
/// 1. 分组中间件只作用于本组路由，组外路由不受影响；
/// 2. 中间件可以短路（写响应 + committed），业务处理器不再执行；
/// 3. 中间件可以读取结果、追加响应头；
/// 4. priority 越大越先进入、越后退出。
///
/// 运行：dart test/blueprint_middleware_verify.dart
const int PORT = 18108;

int _failed = 0;

void check(String name, bool ok, [dynamic detail]) {
  print('${ok ? "PASS" : "FAIL"}  $name${detail == null ? "" : "  -> $detail"}');
  if (!ok) _failed++;
}

/// 鉴权：没有 X-Token 直接 401，短路整条链（写状态码与 body，由框架统一写出）
class AuthMiddleware extends MiddlewareAdapter {
  AuthMiddleware() : super(name: 'auth', priority: 100);

  @override
  Future<Context> handle(Context context, Function onFinished, Function onError) async {
    String token = context.request.req.headers.value('X-Token');
    if (token != 'secret') {
      context.response.statusCode = HttpStatus.unauthorized;
      context.response.body = {'status': 401, 'error': 'Unauthorized'};
      // 不调用 onFinished：业务处理器不执行
      return context;
    }
    return await onFinished();
  }
}

/// 记录进入/退出顺序，并在响应上留一个标记
class TraceMiddleware extends MiddlewareAdapter {
  final String label;
  final List<String> trace;

  TraceMiddleware(this.label, this.trace, {int priority = 0}) : super(name: 'trace-$label', priority: priority);

  @override
  Future<Context> handle(Context context, Function onFinished, Function onError) async {
    trace.add('in:$label');
    Context result = await onFinished();
    trace.add('out:$label');
    result.response.headers.set('X-Group-Trace', trace.join(','));
    return result;
  }
}

Future<void> main(List<String> arguments) async {
  Application app = Application()
    ..args(['--application.environment=dev', '--application.resourceDir=/test/example/blueprint_resources/']);
  await app.init();

  List<String> apiTrace = <String>[];
  List<String> publicTrace = <String>[];
  Blueprint api = Blueprint('api', prefix: '/api')
    ..use(AuthMiddleware())
    ..use(TraceMiddleware('low', apiTrace, priority: 1))
    ..use(TraceMiddleware('high', apiTrace, priority: 10));

  api.get('/secret', (Context context, [HttpRequest req, HttpResponse res]) async {
    return {'secret': true};
  });
  api.post('/submit', (Context context, [HttpRequest req, HttpResponse res]) async {
    return {'submitted': true};
  });

  Blueprint open = Blueprint('open', prefix: '/public')
    ..use(TraceMiddleware('pub', publicTrace));
  open.get('/ping', (Context context, [HttpRequest req, HttpResponse res]) async {
    return {'pong': true};
  });

  app.registerBlueprint(api);
  app.registerBlueprint(open);

  app.listen(PORT);
  check('server running', await _waitRunning(), Application.getApplicationContext().currentStage);

  HttpClient client = HttpClient()..connectionTimeout = Duration(seconds: 5);

  // 1. 无令牌被短路
  _Resp unauthorized = await _get(client, '/api/secret', {});
  check('group middleware blocks', unauthorized.status == 401, unauthorized.status);
  check('short circuit body', unauthorized.body.contains('Unauthorized'), unauthorized.body);

  // 2. 带令牌通过，且带分组头（高优先级先进入）
  _Resp authorized = await _get(client, '/api/secret', {'X-Token': 'secret'});
  check('authorized 200', authorized.status == 200, authorized.status);
  String traceHeader = authorized.headers['x-group-trace'];
  check('trace header present', traceHeader != null, traceHeader);
  check('priority order respected', traceHeader == 'in:high,in:low,out:low,out:high', traceHeader);

  // 3. 组外路由不带分组头
  _Resp ping = await _get(client, '/public/ping', {});
  check('other group 200', ping.status == 200, ping.status);
  check('other group has own trace', ping.headers['x-group-trace'] == 'in:pub,out:pub', ping.headers['x-group-trace']);
  check('other group not blocked', ping.body.contains('pong'), ping.body);

  // 4. POST 同样走分组中间件
  _Resp postUnauthorized = await _post(client, '/api/submit', {});
  check('post blocked', postUnauthorized.status == 401, postUnauthorized.status);
  _Resp postAuthorized = await _post(client, '/api/submit', {'X-Token': 'secret'});
  check('post authorized', postAuthorized.status == 200 && postAuthorized.body.contains('submitted'),
      '${postAuthorized.status} ${postAuthorized.body}');

  // 5. 未注册路径仍是 404
  _Resp missing = await _get(client, '/api/nope', {'X-Token': 'secret'});
  check('unknown in group 404', missing.status == 404, missing.status);

  client.close(force: true);
  await app.close();
  print(_failed == 0 ? '\nALL PASSED' : '\n$_failed CHECK(S) FAILED');
  exit(_failed == 0 ? 0 : 1);
}

class _Resp {
  final int status;
  final String body;
  final Map<String, String> headers;

  _Resp(this.status, this.body, this.headers);
}

Future<_Resp> _get(HttpClient client, String path, Map<String, String> headers) async {
  HttpClientRequest req = await client.getUrl(Uri.parse('http://127.0.0.1:$PORT$path'));
  headers.forEach((k, v) => req.headers.set(k, v));
  HttpClientResponse res = await req.close();
  String body = await utf8.decoder.bind(res).join();
  return _Resp(res.statusCode, body, _headers(res));
}

Future<_Resp> _post(HttpClient client, String path, Map<String, String> headers) async {
  HttpClientRequest req = await client.postUrl(Uri.parse('http://127.0.0.1:$PORT$path'));
  req.headers.contentType = ContentType.json;
  headers.forEach((k, v) => req.headers.set(k, v));
  req.write('{}');
  HttpClientResponse res = await req.close();
  String body = await utf8.decoder.bind(res).join();
  return _Resp(res.statusCode, body, _headers(res));
}

Map<String, String> _headers(HttpClientResponse res) {
  Map<String, String> map = <String, String>{};
  res.headers.forEach((String name, List<String> values) {
    map[name.toLowerCase()] = values.join(',');
  });
  return map;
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