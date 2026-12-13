import 'dart:io';

import 'package:Q/src/Application.dart';
import 'package:Q/src/aware/ApplicationHttpServerAware.dart';
import 'package:Q/src/delegate/ApplicationHttpServerDelegate.dart';

/// HTTPS 服务器委托。
///
/// 历史版本这里是一套独立实现，只回固定字符串 `HTTPS Server Running`，
/// 完全绕过了拦截器、中间件、路由与静态资源——一旦有人用它监听，
/// 整个框架等于不工作。现在它只做一件事：校验 HTTPS 配置已开启，
/// 然后把监听请求交给真正的 [ApplicationHttpServerDelegate]，
/// 由后者根据 `https.enabled` 决定 `bind` 还是 `bindSecure`。
class ApplicationHttpsServerDelegate implements ApplicationHttpServerAware {
  final Application application;

  ApplicationHttpsServerDelegate(this.application);

  ApplicationHttpServerDelegate get _delegate => ApplicationHttpServerDelegate.from(application);

  @override
  Future<void> listen(int port, {InternetAddress internetAddress}) async {
    var httpsConfigure = application.applicationContext.configuration.httpsConfigure;
    if (httpsConfigure == null || httpsConfigure.enabled != true) {
      throw StateError('HTTPS is not enabled. Please set application.configure.https.enabled = true.');
    }
    if (!httpsConfigure.isValid()) {
      throw StateError(
          'Invalid HTTPS configuration: certificatePath / privateKeyPath must point to existing files '
          '(certificatePath=${httpsConfigure.certificatePath}, privateKeyPath=${httpsConfigure.privateKeyPath})');
    }
    await _delegate.listen(port, internetAddress: internetAddress);
  }

  Future<dynamic> close({Duration drainTimeout = const Duration(seconds: 5)}) {
    return _delegate.close(drainTimeout: drainTimeout);
  }
}