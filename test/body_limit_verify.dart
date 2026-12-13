import 'dart:convert';
import 'dart:io';

import 'package:Q/Q.dart';

/// 请求体上限校验脚本：超过 `server.maxRequestBodySize` 必须得到 `413`。
///
/// 覆盖两条路径：
/// 1. 带 `Content-Length` 的请求在入口就被拒绝，不读请求体；
/// 2. 分块传输（chunked）没有长度可预判，由 resolver 读取时的累计字节数兜住。
///
/// 运行：dart test/body_limit_verify.dart
const int PORT = 18102;

int _failed = 0;

void check(String name, bool ok, [dynamic detail]) {
  print('${ok ? "PASS" : "FAIL"}  $name${detail == null ? "" : "  -> $detail"}');
  if (!ok) _failed++;
}

Future<void> main(List<String> arguments) async {
  Application app = Application()
    ..args(['--application.environment=dev', '--application.resourceDir=/test/example/limit_resources/']);
  await app.init();
  // 注意：JSON 请求体在 createContext 阶段就被 resolver 读完，
  // 所以处理器里不要再直接读 req，这里只返回常量。
  app.post('/ok', (Context context, [HttpRequest req, HttpResponse res]) async {
    return '{"ok":true}';
  });
  app.listen(PORT);
  check('server running', await _waitRunning(), Application.getApplicationContext().currentStage);

  HttpClient client = HttpClient()..connectionTimeout = Duration(seconds: 10);
  Uri uri = Uri.parse('http://127.0.0.1:$PORT/ok');
  String big = List.filled(4096, 'x').join();

  // 1. 明确声明 Content-Length 的超大请求：入口直接拒绝
  HttpClientRequest declared = await client.postUrl(uri);
  declared.headers.contentType = ContentType.json;
  declared.contentLength = big.length;
  declared.write(big);
  HttpClientResponse declaredRes = await declared.close();
  String declaredBody = await utf8.decoder.bind(declaredRes).join();
  check('declared 413', declaredRes.statusCode == HttpStatus.requestEntityTooLarge, declaredRes.statusCode);
  check('declared json body', declaredBody.contains('Payload Too Large'), declaredBody);
  check('declared connection close', declaredRes.headers.value('connection') == 'close', declaredRes.headers.value('connection'));

  // 2. 分块传输，无法靠 Content-Length 预判
  HttpClientRequest chunked = await client.postUrl(uri);
  chunked.headers.contentType = ContentType.json;
  chunked.contentLength = -1; // 触发 chunked
  chunked.write(big);
  HttpClientResponse chunkedRes = await chunked.close();
  String chunkedBody = await utf8.decoder.bind(chunkedRes).join();
  check('chunked 413', chunkedRes.statusCode == HttpStatus.requestEntityTooLarge, chunkedRes.statusCode);
  check('chunked no 500', chunkedRes.statusCode != HttpStatus.internalServerError, chunkedRes.statusCode);
  check('chunked json body', chunkedBody.contains('Payload Too Large'), chunkedBody);

  // 3. 正常大小仍然可用（同一个长连接上继续请求）
  HttpClientRequest small = await client.postUrl(uri);
  small.headers.contentType = ContentType.json;
  small.write('{"hello":"world"}');
  HttpClientResponse smallRes = await small.close();
  String smallBody = await utf8.decoder.bind(smallRes).join();
  check('small 200', smallRes.statusCode == HttpStatus.ok, smallRes.statusCode);
  check('small body', smallBody.contains('ok'), smallBody);

  // 4. 配置解析：10485760 / "10mb" / "512kb" 都要能读
  check('size unit mb', _parseSize('10mb') == 10 * 1024 * 1024, _parseSize('10mb'));
  check('size unit kb', _parseSize('512kb') == 512 * 1024, _parseSize('512kb'));
  check('size raw int', _parseSize(10485760) == 10485760, _parseSize(10485760));

  client.close(force: true);
  await app.close();
  print(_failed == 0 ? '\nALL PASSED' : '\n$_failed CHECK(S) FAILED');
  exit(_failed == 0 ? 0 : 1);
}

int _parseSize(dynamic value) {
  // 直接复用配置类的解析逻辑：构造一个最小配置并读回 maxRequestBodySize
  ServerConfigure configure = ServerConfigure();
  configure.init(ApplicationConfiguration({'server.maxRequestBodySize': value}, 0));
  return configure.maxRequestBodySize;
}

Future<bool> _waitRunning() async {
  for (int i = 0; i < 50; i++) {
    if (Application.getApplicationContext().currentStage == ApplicationStage.RUNNING) return true;
    await Future.delayed(Duration(milliseconds: 100));
  }
  return false;
}