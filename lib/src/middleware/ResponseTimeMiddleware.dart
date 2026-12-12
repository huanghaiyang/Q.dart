import 'package:Q/src/Context.dart';
import 'package:Q/src/ResponseProcessor.dart';

/// 响应耗时处理器。
///
/// 读取服务器在请求开始时写入的时间戳（[REQUEST_START_AT]），
/// 在响应写出前把耗时写进响应头。属于写前处理，无法用 AFTER 中间件实现。
///
/// ```dart
/// app.addResponseProcessor(ResponseTimeMiddleware());
/// ```
class ResponseTimeMiddleware implements ResponseProcessor {
  @override
  String get name => 'response_time';

  @override
  int get order => 100;

  /// 响应头名称
  final String headerName;

  ResponseTimeMiddleware({this.headerName = 'X-Response-Time'});

  @override
  Future<void> process(Context context) async {
    if (context.response.headers == null || context.response.headers.value(headerName) != null) {
      return;
    }
    DateTime startAt = _startAt(context);
    if (startAt == null) {
      return;
    }
    Duration cost = DateTime.now().difference(startAt);
    context.response.headers.set(headerName, '${cost.inMilliseconds}ms');
  }

  DateTime _startAt(Context context) {
    dynamic attribute = context.getAttribute(REQUEST_START_AT);
    if (attribute == null) {
      return null;
    }
    dynamic value = attribute.value;
    return value is DateTime ? value : null;
  }
}