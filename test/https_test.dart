import 'dart:io';

import 'package:Q/src/configure/HttpsConfigure.dart';
import 'package:test/test.dart';

/// HTTPS 配置层单元测试。
///
/// 重点：`https.enabled = true` 但证书不可用时必须抛错，
/// 绝不允许静默退化成明文 HTTP（本轮修复前的真实行为）。
void main() {
  String certPath = 'test/example/https_resources/cert.pem';
  String keyPath = 'test/example/https_resources/key.pem';

  group('HttpsConfigure 默认值', () {
    test('未 init 时字段可用且 HTTPS 关闭', () {
      HttpsConfigure configure = HttpsConfigure();
      expect(configure.enabled, isFalse);
      expect(configure.certificatePath, isEmpty);
      expect(configure.privateKeyPath, isEmpty);
      expect(configure.tlsVersions, isEmpty);
      expect(configure.cipherSuites, isEmpty);
      expect(configure.clientCertificateRequired, isFalse);
      // 旧实现这里会在 null 上抛 NoSuchMethodError
      expect(configure.isValid(), isTrue);
    });

    test('关闭状态不构建 SecurityContext 而是抛错', () {
      expect(() => HttpsConfigure().createSecurityContext(), throwsStateError);
    });
  });

  group('HttpsConfigure.createSecurityContext', () {
    test('证书路径为空时抛 StateError', () {
      HttpsConfigure configure = HttpsConfigure()..enabled = true;
      expect(configure.isValid(), isFalse);
      expect(() => configure.createSecurityContext(), throwsStateError);
    });

    test('证书文件不存在时抛 StateError', () {
      HttpsConfigure configure = HttpsConfigure()
        ..enabled = true
        ..certificatePath = 'test/example/https_resources/missing.pem'
        ..privateKeyPath = keyPath;
      expect(() => configure.createSecurityContext(), throwsStateError);
    });

    test('私钥内容非法时抛 StateError 且信息包含私钥路径', () {
      File tmp = File('test/.tmp_sqlite/bad_key.pem');
      if (!tmp.parent.existsSync()) tmp.parent.createSync(recursive: true);
      tmp.writeAsStringSync('not a pem');
      HttpsConfigure configure = HttpsConfigure()
        ..enabled = true
        ..certificatePath = certPath
        ..privateKeyPath = tmp.path;
      expect(
        () => configure.createSecurityContext(),
        throwsA(predicate((e) => e is StateError && e.message.contains('私钥'))),
      );
      tmp.deleteSync();
    });

    test('合法自签证书可构建 SecurityContext', () {
      HttpsConfigure configure = HttpsConfigure()
        ..enabled = true
        ..certificatePath = certPath
        ..privateKeyPath = keyPath;
      expect(configure.isValid(), isTrue);
      SecurityContext context = configure.createSecurityContext();
      expect(context, isNotNull);
      expect(context, isA<SecurityContext>());
    });

    test('要求客户端证书但缺少 CA 路径时抛错', () {
      HttpsConfigure configure = HttpsConfigure()
        ..enabled = true
        ..certificatePath = certPath
        ..privateKeyPath = keyPath
        ..clientCertificateRequired = true;
      expect(
        () => configure.createSecurityContext(),
        throwsA(predicate((e) => e is StateError && e.message.contains('trustedCaCertificatePath'))),
      );
    });

    test('CA 路径指向不存在的文件时抛错', () {
      HttpsConfigure configure = HttpsConfigure()
        ..enabled = true
        ..certificatePath = certPath
        ..privateKeyPath = keyPath
        ..clientCertificateRequired = true
        ..trustedCaCertificatePath = 'test/example/https_resources/no-ca.pem';
      expect(() => configure.createSecurityContext(), throwsStateError);
    });
  });

  group('HttpsConfigure.unsupportedOptions', () {
    test('默认无告警', () {
      expect(HttpsConfigure().unsupportedOptions, isEmpty);
    });

    test('dart:io 无法生效的选项会被明确列出', () {
      HttpsConfigure configure = HttpsConfigure()
        ..tlsVersions = <String>['1.2', '1.3']
        ..cipherSuites = <String>['TLS_AES_128_GCM_SHA256']
        ..enableHttp2 = true
        ..enableTls13 = true;
      List<String> options = configure.unsupportedOptions;
      expect(options.length, 4);
      expect(options.any((o) => o.contains('tlsVersions')), isTrue);
      expect(options.any((o) => o.contains('cipherSuites')), isTrue);
      expect(options.any((o) => o.contains('enableHttp2')), isTrue);
      expect(options.any((o) => o.contains('enableTls13')), isTrue);
    });
  });
}