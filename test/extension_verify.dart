import 'dart:convert';
import 'dart:io';

import 'package:Q/Q.dart';

int _failed = 0;

const int PORT = 18099;

void check(String name, bool ok, [dynamic detail]) {
  print('${ok ? "PASS" : "FAIL"}  $name${detail == null ? "" : "  -> $detail"}');
  if (!ok) _failed++;
}

Future<void> main(List<String> arguments) async {
  corsRules();
  staticPathRules();
  await serverPipeline();
  print(_failed == 0 ? '\nALL PASSED' : '\n$_failed CHECK(S) FAILED');
  exit(_failed == 0 ? 0 : 1);
}

void corsRules() {
  CorsConfigure cors = CorsConfigure(allowedOrigins: ['https://*.example.com'], allowedMethods: ['GET', 'POST'], maxAge: 600);
  check('cors wildcard origin allowed', cors.isOriginAllowed('https://api.example.com'));
  check('cors wildcard origin rejected', !cors.isOriginAllowed('https://example.org'));
  check('cors echo origin', cors.resolveOrigin('https://api.example.com') == 'https://api.example.com');
  check('cors preflight headers', cors.preflightHeaders(requestOrigin: 'https://api.example.com').containsKey(CorsHeaders.ALLOW_METHODS));
  check('cors max age', cors.preflightHeaders(requestOrigin: 'https://api.example.com')[CorsHeaders.MAX_AGE] == '600');

  CorsConfigure credentials = CorsConfigure(allowedOrigins: [], allowedCredentials: ['true']);
  // 安全修复：允许所有来源与「携带凭证」互斥，未配置来源时必须拒绝回显
  check('cors credentials denied without allowlist', credentials.resolveOrigin('http://localhost:3000') == '');
  check('cors credentials header absent', credentials.responseHeaders('http://localhost:3000').isEmpty);
  check('cors credentials not allowed', !credentials.isOriginAllowed('http://localhost:3000'));

  CorsConfigure credentialsWithList =
      CorsConfigure(allowedOrigins: ['http://localhost:3000'], allowedCredentials: ['true']);
  check('cors credentials echo with allowlist',
      credentialsWithList.resolveOrigin('http://localhost:3000') == 'http://localhost:3000');
  check('cors credentials header with allowlist',
      credentialsWithList.responseHeaders('http://localhost:3000')[CorsHeaders.ALLOW_CREDENTIALS] == 'true');

  CorsConfigure open = CorsConfigure(allowedOrigins: []);
  check('cors default wildcard', open.resolveOrigin('http://any.host') == '*');
  check('cors default methods', open.allowedMethodsValue.contains('PATCH'));
  check('cors denied origin', CorsConfigure(allowedOrigins: ['https://a.com']).responseHeaders('https://b.com').isEmpty);
}

void staticPathRules() {
  check('pattern normalize', StaticResourceHelper.normalizePattern('/assets/**') == '/assets');
  check('pattern normalize slash', StaticResourceHelper.normalizePattern('assets/') == '/assets');
  check('sanitize simple', StaticResourceHelper.sanitize('/css/app.css') == 'css/app.css');
  check('sanitize traversal', StaticResourceHelper.sanitize('/a/../../etc/passwd') == '');
  check('sanitize encoded traversal', StaticResourceHelper.sanitize('/%2e%2e%2fsecret') == '');
  check('sanitize backslash', StaticResourceHelper.sanitize('/a\\b.css') == '');
  check('mime js', StaticResourceHelper.contentTypeOf('app.js').mimeType == 'application/javascript');
  check('mime unknown', StaticResourceHelper.contentTypeOf('app.unknown').mimeType == 'application/octet-stream');

  StaticResource resource = StaticResource('/assets', './test/example');
  check('resource matches', resource.matches('/assets/a.css'));
  check('resource not matches', !resource.matches('/assetsx/a.css'));
  check('resource relative', resource.relativePath('/assets/a/b.css') == 'a/b.css');
  check('resource resolve', resource.resolve('/assets/20180902193200.jpg') != null);
  check('resource resolve escape', resource.resolve('/assets/../../Q.dart/pubspec.yaml') == null);

  // Range 头解析
  RangeResult head = StaticResourceHelper.resolveRange('bytes=0-9', 100);
  check('range head', head.requested && head.satisfiable && head.start == 0 && head.end == 9 && head.length == 10);
  RangeResult tail = StaticResourceHelper.resolveRange('bytes=90-', 100);
  check('range open end', tail.satisfiable && tail.start == 90 && tail.end == 99);
  RangeResult suffix = StaticResourceHelper.resolveRange('bytes=-5', 100);
  check('range suffix', suffix.satisfiable && suffix.start == 95 && suffix.end == 99);
  RangeResult clamped = StaticResourceHelper.resolveRange('bytes=90-500', 100);
  check('range clamp', clamped.satisfiable && clamped.end == 99);
  RangeResult overflow = StaticResourceHelper.resolveRange('bytes=200-300', 100);
  check('range unsatisfiable', overflow.requested && !overflow.satisfiable);
  RangeResult multi = StaticResourceHelper.resolveRange('bytes=0-1,5-9', 100);
  check('range multi takes first', multi.satisfiable && multi.end == 1);
  RangeResult badUnit = StaticResourceHelper.resolveRange('items=0-9', 100);
  check('range unknown unit ignored', !badUnit.requested);
  check('range content range text', head.contentRange(100) == 'bytes 0-9/100', head.contentRange(100));
}

Future<void> serverPipeline() async {
  Directory assets = Directory('${Directory.current.path}/.tmp_static_check');
  if (!assets.existsSync()) assets.createSync(recursive: true);
  File('${assets.path}/hello.txt').writeAsStringSync('hello static');
  String rangeContent = List.filled(100, 'a').join();
  File('${assets.path}/range.bin').writeAsStringSync(rangeContent);

  Application app = Application()
    ..args(['--application.environment=dev', '--application.resourceDir=/example/resources/']);
  await app.init();
  app.serveStatic('/assets', assets.path, cacheSeconds: 60);
  // 写前处理器：压缩 + 响应耗时
  app.addResponseProcessor(CompressionMiddleware(minSize: 64));
  app.addResponseProcessor(ResponseTimeMiddleware());
  app.get('/big', (Context context, [HttpRequest req, HttpResponse res]) async {
    return List.filled(2048, 'x').join();
  });
  app.get('/boom', (Context context, [HttpRequest req, HttpResponse res]) async {
    throw Exception('boom');
  });
  app.post('/only-post', (Context context, [HttpRequest req, HttpResponse res]) async {
    return 'created';
  });
  app.listen(PORT);
  check('server running', await _waitRunning(), Application.getApplicationContext().currentStage);

  HttpClient client = HttpClient();
  Uri uri(String path) => Uri.parse('http://127.0.0.1:$PORT$path');

  // 1. 跨域预检
  HttpClientRequest preflight = await client.openUrl('OPTIONS', uri('/boom'));
  preflight.headers.set(CorsHeaders.ORIGIN, 'https://a.example.com');
  preflight.headers.set(CorsHeaders.REQUEST_METHOD, 'POST');
  HttpClientResponse preflightRes = await preflight.close();
  check('preflight status 204', preflightRes.statusCode == HttpStatus.noContent, preflightRes.statusCode);
  check('preflight allow-origin', preflightRes.headers.value(CorsHeaders.ALLOW_ORIGIN) == '*', preflightRes.headers.value(CorsHeaders.ALLOW_ORIGIN));
  check('preflight allow-methods', (preflightRes.headers.value(CorsHeaders.ALLOW_METHODS) ?? '').contains('POST'));
  await preflightRes.drain();

  // 2. 业务异常 -> 全局异常处理器（默认 500 + JSON，且保留跨域头）
  HttpClientRequest boom = await client.getUrl(uri('/boom'));
  boom.headers.set(CorsHeaders.ORIGIN, 'https://a.example.com');
  HttpClientResponse boomRes = await boom.close();
  String boomBody = await utf8.decoder.bind(boomRes).join();
  check('exception 500', boomRes.statusCode == HttpStatus.internalServerError, boomRes.statusCode);
  check('exception json', boomRes.headers.contentType?.mimeType == 'application/json', boomRes.headers.contentType);
  check('exception no leak', !boomBody.contains('boom'), boomBody);
  check('exception keeps cors', boomRes.headers.value(CorsHeaders.ALLOW_ORIGIN) == '*');

  // 3. 静态资源
  HttpClientResponse staticRes = await (await client.getUrl(uri('/assets/hello.txt'))).close();
  String staticBody = await utf8.decoder.bind(staticRes).join();
  check('static 200', staticRes.statusCode == HttpStatus.ok, staticRes.statusCode);
  check('static body', staticBody == 'hello static', staticBody);
  check('static content type', staticRes.headers.contentType?.mimeType == 'text/plain');
  check('static cache control', (staticRes.headers.value('cache-control') ?? '').contains('max-age=60'));

  // 4. 条件请求 304
  String etag = staticRes.headers.value('etag');
  HttpClientRequest conditional = await client.getUrl(uri('/assets/hello.txt'));
  conditional.headers.set('if-none-match', etag);
  HttpClientResponse conditionalRes = await conditional.close();
  await conditionalRes.drain();
  check('static 304', conditionalRes.statusCode == HttpStatus.notModified, conditionalRes.statusCode);

  // 5. HEAD
  HttpClientResponse headRes = await (await client.openUrl('HEAD', uri('/assets/hello.txt'))).close();
  String headBody = await utf8.decoder.bind(headRes).join();
  check('static HEAD 200', headRes.statusCode == HttpStatus.ok, headRes.statusCode);
  check('static HEAD empty body', headBody.isEmpty, headBody);
  check('static HEAD content length', headRes.headers.contentLength == 'hello static'.length, headRes.headers.contentLength);

  // 6. Range 分段下载
  HttpClientResponse fullRes = await (await client.getUrl(uri('/assets/range.bin'))).close();
  await fullRes.drain();
  check('static accept-ranges', fullRes.headers.value('accept-ranges') == 'bytes', fullRes.headers.value('accept-ranges'));

  HttpClientRequest rangeReq = await client.getUrl(uri('/assets/range.bin'));
  rangeReq.headers.set(HttpHeaders.rangeHeader, 'bytes=10-19');
  HttpClientResponse rangeRes = await rangeReq.close();
  String rangeBody = await utf8.decoder.bind(rangeRes).join();
  check('range 206', rangeRes.statusCode == HttpStatus.partialContent, rangeRes.statusCode);
  check('range content-range', rangeRes.headers.value('content-range') == 'bytes 10-19/100', rangeRes.headers.value('content-range'));
  check('range content-length', rangeRes.headers.contentLength == 10, rangeRes.headers.contentLength);
  check('range body', rangeBody.length == 10 && rangeBody == rangeContent.substring(10, 20), rangeBody);

  HttpClientRequest suffixReq = await client.getUrl(uri('/assets/range.bin'));
  suffixReq.headers.set(HttpHeaders.rangeHeader, 'bytes=-5');
  HttpClientResponse suffixRes = await suffixReq.close();
  String suffixBody = await utf8.decoder.bind(suffixRes).join();
  check('range suffix 206', suffixRes.statusCode == HttpStatus.partialContent, suffixRes.statusCode);
  check('range suffix content-range', suffixRes.headers.value('content-range') == 'bytes 95-99/100', suffixRes.headers.value('content-range'));

  HttpClientRequest overflowReq = await client.getUrl(uri('/assets/range.bin'));
  overflowReq.headers.set(HttpHeaders.rangeHeader, 'bytes=500-600');
  HttpClientResponse overflowRes = await overflowReq.close();
  await overflowRes.drain();
  check('range 416', overflowRes.statusCode == HttpStatus.requestedRangeNotSatisfiable, overflowRes.statusCode);
  check('range 416 content-range', overflowRes.headers.value('content-range') == 'bytes */100', overflowRes.headers.value('content-range'));

  // If-Range 与当前 ETag 不一致时必须回完整内容
  HttpClientRequest staleRange = await client.getUrl(uri('/assets/range.bin'));
  staleRange.headers.set(HttpHeaders.rangeHeader, 'bytes=0-9');
  staleRange.headers.set('if-range', '"stale-etag"');
  HttpClientResponse staleRangeRes = await staleRange.close();
  String staleRangeBody = await utf8.decoder.bind(staleRangeRes).join();
  check('if-range mismatch falls back 200', staleRangeRes.statusCode == HttpStatus.ok, staleRangeRes.statusCode);
  check('if-range mismatch full body', staleRangeBody.length == 100, staleRangeBody.length);

  // 7. 方法不支持 -> 405 + Allow
  HttpClientResponse notAllowed = await (await client.getUrl(uri('/only-post'))).close();
  String notAllowedBody = await utf8.decoder.bind(notAllowed).join();
  check('405 status', notAllowed.statusCode == HttpStatus.methodNotAllowed, notAllowed.statusCode);
  check('405 allow header', (notAllowed.headers.value('allow') ?? '').contains('POST'), notAllowed.headers.value('allow'));
  check('405 json body', notAllowedBody.contains('Method Not Allowed'), notAllowedBody);

  // 8. 未匹配路由 404，仍带跨域头
  HttpClientRequest missing = await client.getUrl(uri('/nope'));
  missing.headers.set(CorsHeaders.ORIGIN, 'https://a.example.com');
  HttpClientResponse missingRes = await missing.close();
  await missingRes.drain();
  check('404 status', missingRes.statusCode == HttpStatus.notFound, missingRes.statusCode);
  check('404 keeps cors', missingRes.headers.value(CorsHeaders.ALLOW_ORIGIN) == '*', missingRes.headers.value(CorsHeaders.ALLOW_ORIGIN));

  // 9. 自定义异常处理器
  app.onException((HttpRequest request, HttpResponse response, dynamic error, StackTrace stackTrace) async {
    response.statusCode = HttpStatus.badGateway;
    response.write('custom handler');
  });
  HttpClientResponse customRes = await (await client.getUrl(uri('/boom'))).close();
  String customBody = await utf8.decoder.bind(customRes).join();
  check('custom handler status', customRes.statusCode == HttpStatus.badGateway, customRes.statusCode);
  check('custom handler body', customBody == 'custom handler', customBody);

  // 10. 响应压缩（写前处理器）
  client.autoUncompress = false;
  HttpClientRequest gzipReq = await client.getUrl(uri('/big'));
  gzipReq.headers.set(HttpHeaders.acceptEncodingHeader, 'gzip');
  HttpClientResponse gzipRes = await gzipReq.close();
  List<int> gzipBytes = await gzipRes.fold<List<int>>(<int>[], (previous, chunk) => previous..addAll(chunk));
  String gzipBody = utf8.decode(GZipCodec().decode(gzipBytes));
  check('gzip content-encoding', gzipRes.headers.value('content-encoding') == 'gzip', gzipRes.headers.value('content-encoding'));
  check('gzip body restored', gzipBody.contains('xxxx') && gzipBody.length >= 2048, gzipBody.length);
  check('gzip content-length', gzipRes.headers.contentLength == gzipBytes.length, gzipRes.headers.contentLength);
  check('gzip vary', (gzipRes.headers.value('vary') ?? '').contains('Accept-Encoding'), gzipRes.headers.value('vary'));

  // 不带 Accept-Encoding 时不压缩（用裸 socket 控制请求头，dart:io 客户端会自动加 accept-encoding）
  Socket rawSocket = await Socket.connect('127.0.0.1', PORT);
  rawSocket.write('GET /big HTTP/1.1\r\nHost: 127.0.0.1:$PORT\r\nX-Response-Time-Probe: 1\r\nConnection: close\r\n\r\n');
  await rawSocket.flush();
  List<int> rawBytes = await rawSocket.fold<List<int>>(<int>[], (previous, chunk) => previous..addAll(chunk));
  String rawResponse = utf8.decode(rawBytes, allowMalformed: true);
  rawSocket.destroy();
  check('no gzip without accept-encoding', !rawResponse.toLowerCase().contains('content-encoding: gzip'), rawResponse.split('\r\n').first);
  check('response-time without client', rawResponse.toLowerCase().contains('x-response-time:'), rawResponse.split('\r\n').first);

  // 11. 响应耗时头（写前处理器）
  check('response-time header', RegExp(r'^\d+ms$').hasMatch(gzipRes.headers.value('X-Response-Time') ?? ''), gzipRes.headers.value('X-Response-Time'));

  client.close(force: true);
  await app.close();
  if (assets.existsSync()) {
    try {
      assets.deleteSync(recursive: true);
    } catch (e) {
      print('cleanup skipped: $e');
    }
  }
}

Future<bool> _waitRunning() async {
  for (int i = 0; i < 50; i++) {
    if (Application.getApplicationContext().currentStage == ApplicationStage.RUNNING) return true;
    await Future.delayed(Duration(milliseconds: 100));
  }
  return false;
}