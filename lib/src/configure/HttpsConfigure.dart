import 'dart:io';
import 'package:Q/src/ApplicationConfiguration.dart';
import 'package:Q/src/configure/AbstractConfigure.dart';
import 'package:Q/src/configure/ApplicationConfigurationNames.dart';
import 'package:Q/src/utils/ConfigureUtil.dart';

abstract class HttpsConfigure extends AbstractConfigure {
  factory HttpsConfigure() => _HttpsConfigure();

  bool get enabled;
  set enabled(bool enabled);

  String get certificatePath;
  set certificatePath(String certificatePath);

  String get privateKeyPath;
  set privateKeyPath(String privateKeyPath);

  String get certificatePassword;
  set certificatePassword(String certificatePassword);

  bool get enableHttp2;
  set enableHttp2(bool enableHttp2);

  bool get enableTls13;
  set enableTls13(bool enableTls13);

  List<String> get tlsVersions;
  set tlsVersions(List<String> tlsVersions);

  List<String> get cipherSuites;
  set cipherSuites(List<String> cipherSuites);

  bool get clientCertificateRequired;
  set clientCertificateRequired(bool clientCertificateRequired);

  String get trustedCaCertificatePath;
  set trustedCaCertificatePath(String trustedCaCertificatePath);

  bool isValid();
  Future<String> getCertificate();
  Future<String> getPrivateKey();

  /// 根据当前配置构建 [SecurityContext]。
  ///
  /// 配置不完整或证书无法解析时抛 [StateError]，由调用方在启动阶段直接失败，
  /// 避免「以为在跑 HTTPS、实际是明文」的静默降级。
  SecurityContext createSecurityContext();

  /// 当前配置里 dart:io 无法生效的选项说明（HTTP/2、指定 TLS 版本、指定密码套件）。
  /// 启动时打印出来，避免用户以为这些开关起作用了。
  List<String> get unsupportedOptions;
}

class _HttpsConfigure implements HttpsConfigure {
  bool _enabled;
  String _certificatePath;
  String _privateKeyPath;
  String _certificatePassword;
  bool _enableHttp2;
  bool _enableTls13;
  List<String> _tlsVersions;
  List<String> _cipherSuites;
  bool _clientCertificateRequired;
  String _trustedCaCertificatePath;

  _HttpsConfigure()
      : _enabled = false,
        // 未 init 直接使用时也要有完整默认值：否则 `!enabled` / 遍历 tlsVersions
        // 会在 null 上抛 NoSuchMethodError，这类错误极难定位。
        _certificatePath = '',
        _privateKeyPath = '',
        _certificatePassword = '',
        _enableHttp2 = false,
        _enableTls13 = false,
        _tlsVersions = <String>[],
        _cipherSuites = <String>[],
        _clientCertificateRequired = false,
        _trustedCaCertificatePath = '';

  @override
  bool get enabled => _enabled;

  @override
  set enabled(bool enabled) => _enabled = enabled;

  @override
  String get certificatePath => _certificatePath;

  @override
  set certificatePath(String certificatePath) => _certificatePath = certificatePath;

  @override
  String get privateKeyPath => _privateKeyPath;

  @override
  set privateKeyPath(String privateKeyPath) => _privateKeyPath = privateKeyPath;

  @override
  String get certificatePassword => _certificatePassword;

  @override
  set certificatePassword(String certificatePassword) => _certificatePassword = certificatePassword;

  @override
  bool get enableHttp2 => _enableHttp2;

  @override
  set enableHttp2(bool enableHttp2) => _enableHttp2 = enableHttp2;

  @override
  bool get enableTls13 => _enableTls13;

  @override
  set enableTls13(bool enableTls13) => _enableTls13 = enableTls13;

  @override
  List<String> get tlsVersions => _tlsVersions;

  @override
  set tlsVersions(List<String> tlsVersions) => _tlsVersions = tlsVersions;

  @override
  List<String> get cipherSuites => _cipherSuites;

  @override
  set cipherSuites(List<String> cipherSuites) => _cipherSuites = cipherSuites;

  @override
  bool get clientCertificateRequired => _clientCertificateRequired;

  @override
  set clientCertificateRequired(bool clientCertificateRequired) => _clientCertificateRequired = clientCertificateRequired;

  @override
  String get trustedCaCertificatePath => _trustedCaCertificatePath;

  @override
  set trustedCaCertificatePath(String trustedCaCertificatePath) => _trustedCaCertificatePath = trustedCaCertificatePath;

  @override
  Future<dynamic> init(ApplicationConfiguration applicationConfiguration) async {
    _enabled = applicationConfiguration.get(HTTPS_ENABLED);
    _certificatePath = applicationConfiguration.get(HTTPS_CERTIFICATE_PATH);
    _privateKeyPath = applicationConfiguration.get(HTTPS_PRIVATE_KEY_PATH);
    _certificatePassword = applicationConfiguration.get(HTTPS_CERTIFICATE_PASSWORD);
    _enableHttp2 = applicationConfiguration.get(HTTPS_ENABLE_HTTP2);
    _enableTls13 = applicationConfiguration.get(HTTPS_ENABLE_TLS13);
    _tlsVersions = ConfigureUtil.convertToListString(applicationConfiguration.get(HTTPS_TLS_VERSIONS));
    _clientCertificateRequired = applicationConfiguration.get(HTTPS_CLIENT_CERTIFICATE_REQUIRED);
    _trustedCaCertificatePath = applicationConfiguration.get(HTTPS_TRUSTED_CA_CERTIFICATE_PATH);
  }

  @override
  bool isValid() {
    if (!enabled) return true;

    if (certificatePath == null || certificatePath.isEmpty) {
      return false;
    }

    if (privateKeyPath == null || privateKeyPath.isEmpty) {
      return false;
    }

    // 检查证书文件是否存在
    File certFile = File(certificatePath);
    if (!certFile.existsSync()) {
      return false;
    }

    // 检查私钥文件是否存在
    File keyFile = File(privateKeyPath);
    if (!keyFile.existsSync()) {
      return false;
    }

    return true;
  }

  @override
  Future<String> getCertificate() async {
    if (certificatePath == null) return null;
    File file = File(certificatePath);
    if (!await file.exists()) return null;
    return await file.readAsString();
  }

  @override
  Future<String> getPrivateKey() async {
    if (privateKeyPath == null) return null;
    File file = File(privateKeyPath);
    if (!await file.exists()) return null;
    return await file.readAsString();
  }

  @override
  SecurityContext createSecurityContext() {
    if (!enabled) {
      throw StateError('HTTPS 未启用（https.enabled = false），无法构建 SecurityContext');
    }
    if (!isValid()) {
      throw StateError(
          'HTTPS 配置不完整：certificatePath / privateKeyPath 必须指向存在的文件（当前 certificatePath=$certificatePath, privateKeyPath=$privateKeyPath）');
    }

    SecurityContext context = SecurityContext();
    try {
      context.useCertificateChainBytes(File(certificatePath).readAsBytesSync());
    } catch (e) {
      throw StateError('加载 HTTPS 证书失败：$certificatePath（$e）');
    }

    try {
      String password = (certificatePassword == null || certificatePassword.isEmpty) ? null : certificatePassword;
      context.usePrivateKeyBytes(File(privateKeyPath).readAsBytesSync(), password: password);
    } catch (e) {
      throw StateError('加载 HTTPS 私钥失败：$privateKeyPath（$e）');
    }

    if (clientCertificateRequired) {
      if (trustedCaCertificatePath == null || trustedCaCertificatePath.isEmpty) {
        throw StateError('clientCertificateRequired = true 时必须配置 https.trustedCaCertificatePath');
      }
      if (!File(trustedCaCertificatePath).existsSync()) {
        throw StateError('客户端 CA 证书不存在：$trustedCaCertificatePath');
      }
      context.setClientAuthorities(trustedCaCertificatePath);
    }

    return context;
  }

  @override
  List<String> get unsupportedOptions {
    List<String> options = <String>[];
    if (tlsVersions != null && tlsVersions.isNotEmpty) {
      options.add('https.tlsVersions 已忽略：dart:io 不提供按配置限制 TLS 版本的能力，实际版本由运行时协商');
    }
    if (cipherSuites != null && cipherSuites.isNotEmpty) {
      options.add('https.cipherSuites 已忽略：dart:io 不提供指定密码套件的能力');
    }
    if (enableHttp2 == true) {
      options.add('https.enableHttp2 已忽略：dart:io 的 HttpServer 不支持 HTTP/2');
    }
    if (enableTls13 == true) {
      options.add('https.enableTls13 已忽略：是否支持 TLS 1.3 取决于运行时（OpenSSL/BoringSSL）版本');
    }
    return options;
  }
}

