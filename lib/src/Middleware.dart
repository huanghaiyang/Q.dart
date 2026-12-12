import 'package:Q/src/Context.dart';

abstract class Middleware {
  MiddlewareType type = MiddlewareType.AFTER;
  int priority = 0; // 优先级，值越大优先级越高
  String name;
  String group;

  Future<Context> handle(Context context, Function onFinished, Function onError);
}

/// 中间件的推荐基类：提供 type/priority/name/group 的默认实现，
/// 业务只需要实现 [Middleware.handle]。
///
/// ```dart
/// class LoggerMiddleware extends MiddlewareAdapter {
///   LoggerMiddleware() : super(type: MiddlewareType.AFTER, name: 'logger');
///
///   @override
///   Future<Context> handle(Context context, Function onFinished, Function onError) async {
///     Context result = await onFinished();
///     print('${result.request.req.method} ${result.response.status}');
///     return result;
///   }
/// }
/// ```
abstract class MiddlewareAdapter implements Middleware {
  @override
  MiddlewareType type;

  @override
  int priority;

  @override
  String name;

  @override
  String group;

  MiddlewareAdapter({
    this.type = MiddlewareType.AFTER,
    this.priority = 0,
    this.name,
    this.group,
  });
}

enum MiddlewareType { BEFORE, AFTER }
