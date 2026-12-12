import 'dart:io';

import 'package:Q/src/Context.dart';
import 'package:Q/src/ResponseProcessor.dart';

/// 访问日志处理器。
///
/// 在响应写出前记录方法、路径、状态码、耗时、来源 IP、UA，
/// 以及可选的请求体 / 响应体（截断到 [maxLogLength]）。
/// 之所以是 [ResponseProcessor]：状态码和响应体在响应写出后已无法读取。
///
/// ```dart
/// app.addResponseProcessor(RequestLogMiddleware());
/// ```
class RequestLogMiddleware implements ResponseProcessor {
  @override
  String get name => 'request_log';

  /// 数值越小越靠后执行：日志要看到其他处理器的最终结果
  @override
  int get order => -100;

  /// 是否记录请求体
  final bool logRequestBody;

  /// 是否记录响应体
  final bool logResponseBody;

  /// 最大日志长度
  final int maxLogLength;

  /// 自定义输出，默认 print
  final void Function(String message) logger;

  RequestLogMiddleware({
    this.logRequestBody = false,
    this.logResponseBody = false,
    this.maxLogLength = 1000,
    this.logger,
  });

  @override
  Future<void> process(Context context) async {
    HttpRequest req = context.request.req;
    StringBuffer buffer = StringBuffer();
    buffer.write('[${DateTime.now().toIso8601String()}] ');
    buffer.write('${req.method} ');
    buffer.write('${req.uri.path} ');
    buffer.write('${context.response.status} ');
    DateTime startAt = _startAt(context);
    if (startAt != null) {
      buffer.write('${DateTime.now().difference(startAt).inMilliseconds}ms ');
    }
    buffer.write('${_remoteAddress(req)} ');

    dynamic body = context.response.body;
    if (body != null) {
      int length = body is List<int> ? body.length : body.toString().length;
      buffer.write('${length}B ');
    }
    buffer.write(req.headers.value('User-Agent') ?? '-');

    if (logRequestBody && context.request.data != null) {
      buffer.write('\nRequest Body: ${_truncate(context.request.data.toString())}');
    }
    if (logResponseBody && body != null) {
      String text = body is List<int> ? '<binary ${body.length} bytes>' : body.toString();
      buffer.write('\nResponse Body: ${_truncate(text)}');
    }

    String message = buffer.toString();
    if (logger != null) {
      logger(message);
    } else {
      print(message);
    }
  }

  DateTime _startAt(Context context) {
    dynamic attribute = context.getAttribute(REQUEST_START_AT);
    if (attribute == null) {
      return null;
    }
    dynamic value = attribute.value;
    return value is DateTime ? value : null;
  }

  String _remoteAddress(HttpRequest req) {
    try {
      return req.connectionInfo?.remoteAddress?.address ?? '-';
    } catch (e) {
      return '-';
    }
  }

  String _truncate(String text) {
    if (text == null) {
      return '';
    }
    if (text.length <= maxLogLength) {
      return text;
    }
    return '${text.substring(0, maxLogLength)}...';
  }
}