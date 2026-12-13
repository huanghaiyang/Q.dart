import 'dart:convert';
import 'dart:io';

import 'package:Q/Q.dart';
import 'package:Q/src/security/csrf/CsrfTokenGenerator.dart';

/// 安全模块校验脚本：CSRF 双提交 + XSS 安全头时机 + 令牌过期语义。
///
/// 运行：dart test/security_verify.dart
const int PORT = 18103;

int _failed = 0;

void check(String name, bool ok, [dynamic detail]) {
  print('${ok ? "PASS" : "FAIL"}  $name${detail == null ? "" : "  -> $detail"}');
  if (!ok) _failed++;
}

Future<void> main(List<String> arguments) async {
  // 生成器纯单元断言，不依赖服务器
  _tokenGeneratorCases();

  Application app = Application()
    ..args(['--application.environment=dev', '--application.resourceDir=/test/example/security_resources/']);
  await app.init();
  app.get('/token', (Context context, [HttpRequest req, HttpResponse res]) async {
    return '{"ok":true}';
  });
  app.post('/token', (Context context, [HttpRequest req, HttpResponse res]) async {
    return '{"posted":true}';
  });
  app.listen(PORT);
  check('server running', await _waitRunning(), Application.getApplicationContext().currentStage);

  HttpClient client = HttpClient()..connectionTimeout = Duration(seconds: 10);

  // 1. GET 下发令牌 Cookie，且不是 httpOnly（双提交要求 JS 可读）
  HttpClientRequest getReq = await client.getUrl(Uri.parse('http://127.0.0.1:$PORT/token'));
  HttpClientResponse getRes = await getReq.close();
  await getRes.drain();
  String setCookie = _pickCookie(getRes.headers[HttpHeaders.setCookieHeader], 'csrf_token');
  check('token cookie issued', setCookie != null && setCookie.contains('csrf_token='), getRes.headers[HttpHeaders.setCookieHeader]);
  check('cookie readable by js', setCookie != null && !setCookie.toLowerCase().contains('httponly'), setCookie);
  check('cookie max-age from config', setCookie != null && setCookie.toLowerCase().contains('max-age=3'), setCookie);
  String cookieValue = _cookieValue(setCookie, 'csrf_token');
  String pureToken = CsrfTokenGenerator.extractToken(cookieValue);
  check('cookie carries expiry payload', pureToken != null && pureToken != cookieValue, pureToken);

  // 2. 安全头必须在响应上真实出现（原实现在响应提交后写入，全部静默失败）
  check('x-frame-options header', getRes.headers.value('x-frame-options') == 'DENY', getRes.headers.value('x-frame-options'));
  check('x-content-type-options header', getRes.headers.value('x-content-type-options') == 'nosniff',
      getRes.headers.value('x-content-type-options'));

  // 3. 带正确令牌的 POST 通过
  HttpClientResponse okRes = await _post(client, '/token', {'X-CSRF-Token': pureToken, 'Cookie': 'csrf_token=$cookieValue'});
  String okBody = await utf8.decoder.bind(okRes).join();
  check('post with valid token 200', okRes.statusCode == HttpStatus.ok, '${okRes.statusCode} $okBody');

  // 4. 缺令牌 403 且是 JSON
  HttpClientResponse missingRes = await _post(client, '/token', {});
  String missingBody = await utf8.decoder.bind(missingRes).join();
  check('post without token 403', missingRes.statusCode == HttpStatus.forbidden, missingRes.statusCode);
  check('403 is json', missingRes.headers.contentType?.mimeType == 'application/json', missingRes.headers.contentType);
  check('403 body has message', missingBody.contains('CSRF Token missing'), missingBody);

  // 5. 头与 Cookie 不一致 403
  HttpClientResponse mismatchRes = await _post(client, '/token',
      {'X-CSRF-Token': 'AAAA$pureToken', 'Cookie': 'csrf_token=$cookieValue'});
  await mismatchRes.drain();
  check('mismatch 403', mismatchRes.statusCode == HttpStatus.forbidden, mismatchRes.statusCode);

  // 6. 过期令牌必须 403，不能 500（原实现 isExpired 抛 Exception 被兜成 500）
  String expired = _expiredToken();
  HttpClientResponse expiredRes = await _post(client, '/token',
      {'X-CSRF-Token': CsrfTokenGenerator.extractToken(expired), 'Cookie': 'csrf_token=$expired'});
  String expiredBody = await utf8.decoder.bind(expiredRes).join();
  check('expired token 403', expiredRes.statusCode == HttpStatus.forbidden, expiredRes.statusCode);
  check('expired token not 500', expiredRes.statusCode != HttpStatus.internalServerError, expiredRes.statusCode);
  check('expired body mentions expired', expiredBody.contains('expired'), expiredBody);

  // 7. 已有令牌时不在响应里轮换（并发/多标签页不会互相作废）
  HttpClientResponse recycleRes = await _post(client, '/token', {'X-CSRF-Token': pureToken, 'Cookie': 'csrf_token=$cookieValue'});
  await recycleRes.drain();
  String recycled = _pickCookie(recycleRes.headers[HttpHeaders.setCookieHeader], 'csrf_token');
  check('no token rotation', recycled == null, recycled);

  // 8. XSS：query 带脚本被拦成 400（之前 res.close 后没有真正中断流程）
  HttpClientRequest xssRes = await client.getUrl(Uri.parse('http://127.0.0.1:$PORT/token?q=%3Cscript%3Ealert(1)%3C/script%3E'));
  HttpClientResponse xssGot = await xssRes.close();
  String xssBody = await utf8.decoder.bind(xssGot).join();
  check('xss query 400', xssGot.statusCode == HttpStatus.badRequest, xssGot.statusCode);
  check('xss body names param', xssBody.contains('query parameter'), xssBody);

  // 9. XSS：请求头带脚本同样 400
  HttpClientRequest headerRes = await client.getUrl(Uri.parse('http://127.0.0.1:$PORT/token'));
  headerRes.headers.set('X-Evil', '<script>alert(1)</script>');
  HttpClientResponse headerGot = await headerRes.close();
  await headerGot.drain();
  check('xss header 400', headerGot.statusCode == HttpStatus.badRequest, headerGot.statusCode);

  // 10. 正常请求仍然可用
  HttpClientRequest plain = await client.getUrl(Uri.parse('http://127.0.0.1:$PORT/token'));
  HttpClientResponse plainGot = await plain.close();
  String plainBody = await utf8.decoder.bind(plainGot).join();
  check('plain GET 200', plainGot.statusCode == HttpStatus.ok, plainGot.statusCode);
  check('plain body ok', plainBody.contains('ok'), plainBody);

  client.close(force: true);
  await app.close();
  print(_failed == 0 ? '\nALL PASSED' : '\n$_failed CHECK(S) FAILED');
  exit(_failed == 0 ? 0 : 1);
}

void _tokenGeneratorCases() {
  String fresh = CsrfTokenGenerator.generateWithTimestamp(maxAgeMilliseconds: 60000);
  check('fresh token extracts', CsrfTokenGenerator.extractToken(fresh) != null);
  check('fresh token not expired', !CsrfTokenGenerator.isExpired(fresh, maxAge: 60000));
  check('fresh token validates', CsrfTokenGenerator.validateAndExtractToken(fresh, maxAge: 60000) != null);

  String stale = CsrfTokenGenerator.generateWithTimestamp(maxAgeMilliseconds: 10);
  SleepHelper.sleepMs(50);
  check('stale token expired', CsrfTokenGenerator.isExpired(stale, maxAge: 10));
  check('stale token returns null not throw',
      CsrfTokenGenerator.validateAndExtractToken(stale, maxAge: 10) == null);

  check('garbage token returns null', CsrfTokenGenerator.validateAndExtractToken('!!!not-base64!!!', maxAge: 60000) == null);
  check('empty token returns null', CsrfTokenGenerator.validateAndExtractToken('', maxAge: 60000) == null);
  // 内嵌 expiry 已过就是过期，即使服务端 maxAge 放得很宽（以更严的一方为准）
  check('embedded expiry wins over long maxAge', CsrfTokenGenerator.isExpired(stale, maxAge: 3600000));
}

String _expiredToken() {
  // 伪造一枚 10 分钟前签发、且已过内嵌 expiry 的令牌
  final now = DateTime.now().millisecondsSinceEpoch;
  Map<String, dynamic> payload = {
    'token': CsrfTokenGenerator.generate(),
    'issuedAt': now - 600000,
    'expiry': now - 1000,
  };
  return base64UrlEncode(utf8.encode(jsonEncode(payload)));
}

class SleepHelper {
  static void sleepMs(int ms) {
    final stopwatch = Stopwatch()..start();
    while (stopwatch.elapsedMilliseconds < ms) {}
  }
}

Future<HttpClientResponse> _post(HttpClient client, String path, Map<String, String> headers) async {
  HttpClientRequest req = await client.postUrl(Uri.parse('http://127.0.0.1:$PORT$path'));
  req.headers.contentType = ContentType.json;
  headers.forEach((k, v) => req.headers.set(k, v));
  req.write('{"hello":"world"}');
  return req.close();
}

String _pickCookie(List<String> setCookies, String name) {
  if (setCookies == null) {
    return null;
  }
  for (String item in setCookies) {
    if (_cookieValue(item, name) != null) {
      return item;
    }
  }
  return null;
}

String _cookieValue(String setCookie, String name) {
  if (setCookie == null) {
    return null;
  }
  for (String part in setCookie.split(';')) {
    String trimmed = part.trim();
    if (trimmed.startsWith('$name=')) {
      return trimmed.substring(name.length + 1);
    }
  }
  return null;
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