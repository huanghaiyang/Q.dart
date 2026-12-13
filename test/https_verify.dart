import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:Q/Q.dart';

/// HTTPS 端到端校验：
/// 1. `https.enabled = true` 时服务真的以 TLS 监听（不是明文，也不是旧实现的固定字符串）；
/// 2. 路由、可观测性探针在 TLS 下正常工作；
/// 3. 明文 HTTP 打到 TLS 端口无法拿到业务响应；
/// 4. 证书配置坏了必须启动失败，不能静默降级成 HTTP。
///
/// 运行：dart test/https_verify.dart
const int PORT = 18109;
const int BROKEN_PORT = 18110;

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

HttpClient _trustingClient() {
  return HttpClient()
    ..connectionTimeout = Duration(seconds: 5)
    ..badCertificateCallback = (X509Certificate cert, String host, int port) => true;
}

Future<void> main(List<String> arguments) async {
  Application app = Application()
    ..args(['--application.environment=dev', '--application.resourceDir=/test/example/https_resources/']);
  await app.init();

  app.get('/secure', (Context context, [HttpRequest req, HttpResponse res]) async {
    return {'secure': true, 'protocol': 'https'};
  });
  app.enableObservability(exposeMetrics: true);

  app.listen(PORT);
  check('https server running', await _waitRunning(), Application.getApplicationContext().currentStage);

  HttpClient client = _trustingClient();
  try {
    HttpClientRequest request = await client.getUrl(Uri.parse('https://127.0.0.1:$PORT/secure'));
    HttpClientResponse response = await request.close();
    String body = await utf8.decoder.bind(response).join();
    check('https route 200', response.statusCode == 200, response.statusCode);
    check('https route goes through framework routing', body.contains('"secure"'), body);
    check('response is json', (response.headers.contentType?.mimeType) == 'application/json',
        response.headers.contentType);
    check('tls peer certificate present', response.certificate != null);
  } catch (e) {
    check('https request', false, e);
  }

  try {
    HttpClientRequest request = await client.getUrl(Uri.parse('https://127.0.0.1:$PORT/health'));
    HttpClientResponse response = await request.close();
    String body = await utf8.decoder.bind(response).join();
    check('https health 200', response.statusCode == 200, response.statusCode);
    check('https health payload', body.contains('UP'), body);
  } catch (e) {
    check('https health', false, e);
  }

  // 明文 HTTP 打到 TLS 端口：不应拿到 200 + 业务响应
  try {
    HttpClient plain = HttpClient()..connectionTimeout = Duration(seconds: 3);
    HttpClientRequest request = await plain.getUrl(Uri.parse('http://127.0.0.1:$PORT/secure'));
    HttpClientResponse response = await request.close();
    String body = await utf8.decoder.bind(response).join();
    check('plain http rejected on tls port', response.statusCode != 200 || !body.contains('secure'),
        '${response.statusCode} $body');
    plain.close(force: true);
  } catch (e) {
    check('plain http rejected on tls port', true, e.runtimeType);
  }

  // 无效路由仍然走框架的 404，而不是旧实现的固定字符串
  try {
    HttpClientRequest request = await client.getUrl(Uri.parse('https://127.0.0.1:$PORT/definitely-missing'));
    HttpClientResponse response = await request.close();
    String body = await utf8.decoder.bind(response).join();
    check('https 404 from framework', response.statusCode == 404, '${response.statusCode} $body');
  } catch (e) {
    check('https 404 from framework', false, e);
  }

  client.close(force: true);
  await app.close(drainTimeout: Duration(seconds: 2));

  // 配置坏了：必须起不来
  Application broken = Application()
    ..args(['--application.environment=dev', '--application.resourceDir=/test/example/https_broken_resources/']);
  await broken.init();
  broken.get('/secure', (Context context, [HttpRequest req, HttpResponse res]) async => {'ok': true});

  bool contextRejected = false;
  try {
    HttpsConfigure configure = broken.applicationContext.configuration.httpsConfigure;
    configure.createSecurityContext();
  } on StateError {
    contextRejected = true;
  }
  check('broken certificate rejected by configure', contextRejected);

  broken.listen(BROKEN_PORT);
  await Future.delayed(Duration(seconds: 1));
  check('broken config does not reach RUNNING',
      broken.applicationContext.currentStage != ApplicationStage.RUNNING,
      broken.applicationContext.currentStage);

  bool nothingListening = false;
  try {
    Socket socket = await Socket.connect('127.0.0.1', BROKEN_PORT, timeout: Duration(seconds: 2));
    socket.destroy();
  } catch (e) {
    nothingListening = true;
  }
  check('broken config binds nothing', nothingListening);

  try {
    await broken.close(drainTimeout: Duration(seconds: 1));
  } catch (e) {
    // 未成功启动时关闭可能抛错，不影响结论
  }

  print(_failed == 0 ? '\nALL PASSED' : '\n$_failed CHECK(S) FAILED');
  exit(_failed == 0 ? 0 : 1);
}