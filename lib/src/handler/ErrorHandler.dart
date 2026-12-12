import 'dart:convert';
import 'dart:io';

/// 自定义异常处理函数签名。
///
/// 参数依次为：当前请求、当前响应、异常对象、异常堆栈。
/// 注册后，请求处理过程中抛出的异常会交给它处理，
/// 需要由实现方自行写入响应并保证 `HttpResponse` 可以被关闭。
typedef ExceptionHandlerCallback = Future<dynamic> Function(
    HttpRequest request, HttpResponse response, dynamic error, StackTrace stackTrace);

/// 全局异常处理器。
///
/// 默认行为：打印堆栈并返回 `500` + JSON 错误体（不泄露异常细节）；
/// 通过 `Application.onException(callback)` 可替换为自定义实现，
/// 例如统一错误码、接入日志系统或返回 HTML 错误页。
class ErrorHandler {
  ErrorHandler._();

  static ErrorHandler _instance;

  static ErrorHandler instance() {
    if (_instance == null) {
      _instance = ErrorHandler._();
    }
    return _instance;
  }

  dynamic _callback;

  bool get hasCustomHandler => _callback != null;

  void register(ExceptionHandlerCallback callback) {
    this._callback = callback;
  }

  void reset() {
    this._callback = null;
  }

  /// 处理异常：优先使用自定义处理器，未注册或处理器自身失败时回落到默认实现。
  Future<dynamic> handle(HttpRequest request, HttpResponse response, dynamic error, StackTrace stackTrace) async {
    this.log(error, stackTrace, null);
    if (hasCustomHandler) {
      try {
        ExceptionHandlerCallback callback = this._callback;
        return await callback(request, response, error, stackTrace);
      } catch (callbackError, callbackStackTrace) {
        this.log(callbackError, callbackStackTrace, 'Q.dart exception handler failed');
      }
    }
    return await this.writeDefault(response);
  }

  /// 默认错误响应：`500` + JSON。
  Future<dynamic> writeDefault(HttpResponse response) async {
    if (response == null) return null;
    try {
      response.statusCode = HttpStatus.internalServerError;
      response.headers.contentType = ContentType.json;
      response.write(jsonEncode({'status': HttpStatus.internalServerError, 'error': 'Internal Server Error'}));
    } catch (e) {
      // 响应可能已经写出部分内容或已关闭，此时无法再修改状态码，忽略即可
    }
    return response;
  }

  void log(dynamic error, [StackTrace stackTrace, String prefix]) {
    String message = prefix == null ? 'Q.dart request error' : prefix;
    print('$message: $error');
    if (stackTrace != null) {
      print('stacktrace: $stackTrace');
    }
  }
}