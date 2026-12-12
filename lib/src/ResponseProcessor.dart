import 'package:Q/src/Context.dart';

/// 请求开始时间在 Context attributes 中的键名，
/// 由 Http 服务器委托写入，供耗时统计类处理器使用。
const String REQUEST_START_AT = 'q.request.startAt';

/// 响应处理器。
///
/// 执行时机：路由结果已完成转换（convertedResult 就绪）、尚未写入 socket 之前。
/// 适合压缩、追加响应头、记录日志等“必须赶在 flush 之前”的工作，
/// 这也是普通 [Middleware] 做不到的事情（AFTER 中间件执行时响应已经写出）。
abstract class ResponseProcessor {
  /// 处理器名称，用于日志与排错
  String get name;

  /// 执行顺序，值越大越先执行
  int get order;

  /// 处理响应，可读写 context.response.body 与 context.response.headers
  Future<void> process(Context context);
}