import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:Q/src/Application.dart';
import 'package:Q/src/ApplicationStage.dart';
import 'package:Q/src/Context.dart';
import 'package:Q/src/Middleware.dart';
import 'package:Q/src/Redirect.dart';
import 'package:Q/src/ResponseEntry.dart';
import 'package:Q/src/ResponseProcessor.dart';
import 'package:Q/src/Router.dart';
import 'package:Q/src/aware/ApplicationHttpServerAware.dart';
import 'package:Q/src/configure/ServerConfigure.dart';
import 'package:Q/src/configure/SecurityConfigure.dart';
import 'package:Q/src/delegate/AbstractDelegate.dart';
import 'package:Q/src/delegate/ApplicationLifecycleDelegate.dart';
import 'package:Q/src/delegate/HttpRequestLifecycleDelegate.dart';
import 'package:Q/src/exception/ConnectionPoolTimeoutException.dart';
import 'package:Q/src/exception/PayloadTooLargeException.dart';
import 'package:Q/src/exception/RouterNotFoundException.dart';
import 'package:Q/src/handler/ErrorHandler.dart';
import 'package:Q/src/handler/StaticResourceHandler.dart';
import 'package:Q/src/helpers/ApplicationHelper.dart';
import 'package:Q/src/helpers/AsyncHelper.dart';
import 'package:Q/src/helpers/ResponseHelper.dart';
import 'package:Q/src/helpers/RouterHelper.dart';
import 'package:Q/src/utils/connectionpool/RouterConnectionPool.dart';
import 'package:Q/src/utils/connectionpool/ConnectionPool.dart';
import 'package:Q/src/interceptor/HttpRequestInterceptorState.dart';
import 'package:Q/src/listener/ApplicationListenerType.dart';
import 'package:Q/src/observability/MetricsCollector.dart';
import 'package:Q/src/request/RequestTimeout.dart';
import 'package:Q/src/request/RouterStage.dart';
import 'package:Q/src/validation/ValidationException.dart';
import 'package:Q/src/exception/XssDetectedException.dart';
import 'package:Q/src/security/xss/XssBodySanitizer.dart';
import 'package:Q/src/websocket/WebSocketRegistry.dart';

abstract class ApplicationHttpServerDelegate extends ApplicationHttpServerAware with AbstractDelegate {
  factory ApplicationHttpServerDelegate(Application application) => _ApplicationHttpServerDelegate(application);

  factory ApplicationHttpServerDelegate.from(Application application) {
    return application.getDelegate(ApplicationHttpServerDelegate);
  }

  Future<dynamic> close({Duration drainTimeout});
}

class _ApplicationHttpServerDelegate implements ApplicationHttpServerDelegate {
  final Application application;

  HttpServer server;
  
  // 路由连接池
  RouterConnectionPool _routerConnectionPool;

  // 停机中标记与在途请求计数（优雅停机靠它判断何时可以真正退出）
  bool _draining = false;
  int _inFlightRequests = 0;

  _ApplicationHttpServerDelegate(this.application) {}

  /// 初始化路由连接池
  void _initRouterConnectionPool() async {
    ServerConfigure serverConfigure = this.application.applicationContext.configuration.serverConfigure;
    // 初始化路由连接池
    _routerConnectionPool = RouterConnectionPool(
      maxConcurrentConnections: serverConfigure.maxConcurrentConnections,
      connectionTimeout: Duration(seconds: serverConfigure.connectionTimeout)
    );
  }

  // ip/端口监听
  @override
  void listen(int port, {InternetAddress internetAddress, int backlog = 5000, bool v6Only = false, bool shared = true}) async {
    try {
      // 初始化路由连接池
      await _initRouterConnectionPool();

      this.application.applicationContext.currentStage = ApplicationStage.STARTING;
      // 默认ipv4
      internetAddress = internetAddress != null ? internetAddress : InternetAddress.loopbackIPv4;
      // 创建服务，启用连接池
      bool httpsEnabled = this.application.applicationContext.configuration.httpsConfigure.enabled == true;
      print('Starting server on $internetAddress:$port with backlog=$backlog${httpsEnabled ? " (HTTPS)" : ""}');
      if (httpsEnabled) {
        SecurityContext securityContext;
        try {
          securityContext = this.application.applicationContext.configuration.httpsConfigure.createSecurityContext();
        } catch (e) {
          // 配置为 HTTPS 但证书不可用：必须直接失败，不能悄悄退化成明文 HTTP
          this.application.applicationContext.currentStage = ApplicationStage.STOPPED;
          print('HTTPS initialization failed: $e');
          rethrow;
        }
        for (String option in this.application.applicationContext.configuration.httpsConfigure.unsupportedOptions) {
          print('HTTPS warning: $option');
        }
        this.server = await HttpServer.bindSecure(
          internetAddress,
          port,
          securityContext,
          backlog: backlog,
          v6Only: v6Only,
          shared: shared,
        );
      } else {
        this.server = await HttpServer.bind(
          internetAddress, 
          port,
          backlog: backlog,
          v6Only: v6Only,
          shared: shared
        );
      }
      // 绑定成功后再触发 onStartup，保证生命周期回调里拿到的 server 是可用的
      ApplicationLifecycleDelegate.from(application).onStartup();
      print('Server bound successfully${httpsEnabled ? " (HTTPS)" : ""}');
      
      // 配置连接池参数
      int sessionTimeout = this.application.applicationContext.configuration.serverConfigure.sessionTimeout;
      this.server.sessionTimeout = sessionTimeout;
      this.application.applicationContext.currentStage = ApplicationStage.RUNNING;
      print('Server started with connection pool enabled.');
      print('Server session timeout: $sessionTimeout seconds');
      print('Max concurrent connections: ${this.application.applicationContext.configuration.serverConfigure.maxConcurrentConnections}');
      
      // 处理请求
      print('Starting to handle requests...');
      int requestCount = 0;
      await for (HttpRequest req in this.server) {
        requestCount++;
        if (requestCount % 100 == 0) {
          print('Handled $requestCount requests');
        }
        // 使用异步处理，避免阻塞事件循环
        Future.microtask(() {
          handleRequest(req).catchError((e, s) {
            print('Exception details:\n $e');
            print('Stack trace:\n $s');
          });
        });
      }
    } catch (e, s) {
      print('Server error: $e');
      print('Stack trace: $s');
      // 尝试关闭服务器
      try {
        if (this.server != null) {
          await this.server.close();
        }
      } catch (closeError) {
        print('Error closing server: $closeError');
      }
    }
  }

  @override
  Future<dynamic> close({Duration drainTimeout = const Duration(seconds: 5)}) async {
    // 先停止接收新连接，再等在途请求结束，最后释放连接池。
    // 顺序反了会让正在处理的请求拿到已被关闭的连接池。
    _draining = true;
    dynamic result;
    if (this.server != null) {
      result = await this.server.close();
    }
    await _drain(drainTimeout);
    if (_routerConnectionPool != null) {
      _routerConnectionPool.close();
    }
    return result;
  }

  /// 等待在途请求结束，最多等 [timeout]
  Future<void> _drain(Duration timeout) async {
    if (_inFlightRequests == 0) {
      return;
    }
    DateTime deadline = DateTime.now().add(timeout);
    while (_inFlightRequests > 0 && DateTime.now().isBefore(deadline)) {
      await Future.delayed(Duration(milliseconds: 20));
    }
  }

  // 请求处理
  Future<dynamic> handleRequest(HttpRequest req) async {
    // 停机中：立刻回 503，让客户端去别的实例重试，而不是被静默挂住
    if (_draining || this.application.applicationContext.currentStage != ApplicationStage.RUNNING) {
      await this._writeErrorToResponse(req.response, HttpStatus.serviceUnavailable, 'Server is shutting down',
          headers: {'Connection': 'close', 'Retry-After': '1'});
      return true;
    }
    if (this.application.applicationContext.currentStage == ApplicationStage.RUNNING) {
      // WebSocket 升级：先跑一遍拦截器链（认证/CSRF/安全头等），
      // 否则注册过的 /ws/* 端点会完全绕过登录与权限校验。
      // 拦截器拒绝（401/403 等）时已经写完响应，直接结束，不再升级。
      if (WebSocketTransformer.isUpgradeRequest(req) &&
          WebSocketRegistry.instance.match(req.uri.path) != null) {
        HttpRequestInterceptorState wsInterceptorState = HttpRequestInterceptorState();
        bool wsAllowed = await this.application.httpRequestInterceptorChain
            .applyPreHandle(req, req.response, wsInterceptorState);
        if (!wsAllowed) {
          return true;
        }
      }
      // 命中端点就直接接管，不进入中间件/路由。
      // 必须在 stopwatch/try 之前处理：升级后的 response 已经交给 socket，
      // 再走 finally 的 makeSureResponseRelease 会去关一个已 detach 的响应。
      if (await WebSocketRegistry.instance.handle(req)) {
        return true;
      }
      HttpResponse res = req.response;
      HttpRequestInterceptorState interceptorState = HttpRequestInterceptorState();
      Context context;
      Stopwatch stopwatch = Stopwatch()..start();
      MetricsCollector metrics = MetricsCollector.instance;
      _inFlightRequests++;
      metrics.begin();

      try {
        // 请求体超限直接拒绝：不进入拦截器/中间件/路由，避免把大包读进内存
        if (await this._rejectOversizedBody(req, res)) {
          return true;
        }
        // 处理拦截
        bool suspend = await this.application.httpRequestInterceptorChain.applyPreHandle(req, res, interceptorState);
        
        // 如果返回true，则继续处理请求
        if (suspend) {
          // 创建请求上下文
          context = await this.application.createContext(req, res, interceptorState: interceptorState);
          context.setAttribute(REQUEST_START_AT, DateTime.now());
          // 请求体 XSS 过滤：解析完成、进入中间件/路由之前做。
          // 放在更早的拦截器阶段会把 body 流消费掉，导致下游解析拿到空数据。
          this._sanitizeRequestBody(req, context);
          // 前置中间件处理
          await this.handleWithMiddleware(
              context,
              MiddlewareType.BEFORE,
              this.application.getDelegate(HttpRequestLifecycleDelegate).onMiddleware,
              this.application.getDelegate(HttpRequestLifecycleDelegate).onMiddlewareError);
          // 匹配路由并处理请求（被中间件短路时跳过路由）
          if (!context.response.committed) {
            await this.applyRouter(context, req);
          }
          // 后置中间件处理
          await this.handleWithMiddleware(
              context,
              MiddlewareType.AFTER,
              this.application.getDelegate(HttpRequestLifecycleDelegate).onMiddleware,
              this.application.getDelegate(HttpRequestLifecycleDelegate).onMiddlewareError);
          // 执行后置拦截器方法
          await this.application.httpRequestInterceptorChain.applyPostHandle(req, res, interceptorState);
        }
      } on SocketException catch (e, s) {
        print('SocketException: $e');
        print('Stack trace: $s');
        // 处理网络异常，确保响应被正确关闭
        try {
          res.statusCode = HttpStatus.serviceUnavailable;
          await res.flush();
        } catch (flushError) {
          print('Error flushing response: $flushError');
        }
      } on PayloadTooLargeException catch (e, s) {
        print('PayloadTooLargeException: $e');
        await this._writeErrorToResponse(res, HttpStatus.requestEntityTooLarge, 'Payload Too Large',
            headers: {'Connection': 'close'});
      } on ValidationException catch (e, s) {
        // 参数校验失败是客户端问题，必须是 400 并带字段级明细
        await this._writeErrorToResponse(res, HttpStatus.badRequest, 'Bad Request',
            details: {'errors': e.errors});
      } on XssDetectedException catch (e, s) {
        // 请求体命中 XSS 载荷：也是客户端问题，400 + 命中字段
        await this._writeErrorToResponse(res, HttpStatus.badRequest, 'Bad Request',
            details: {'field': e.field, 'reason': 'xss_payload_detected'});
      } catch (e, s) {
        // 统一交给全局异常处理器（默认 500 + JSON），保证请求一定拿到响应
        await ErrorHandler.instance().handle(req, res, e, s);
        context?.response?.committed = true;
        try {
          this.application.trigger(ApplicationListenerType.ERROR, [e, s]);
        } catch (triggerError) {
          print('Error triggering ERROR listener: $triggerError');
        }
      } finally {
        // 确保响应被正确释放
        try {
          await ApplicationHelper.makeSureResponseRelease(res);
        } catch (e) {
          print('Error releasing response: $e');
        }
        _inFlightRequests--;
        metrics.end(res.statusCode, stopwatch.elapsed);
        metrics.recordPath(req.uri.path);
      }
      
      return true;
    }
    return false;
  }

  /// 请求体 XSS 过滤。
  ///
  /// 只在 `security.xss.enabled = true` 且 content-type 命中
  /// `security.xss.protectedContentTypes` 时生效；
  /// `blockRequest = true` 抛 [XssDetectedException] → 400，
  /// 否则把命中的字段替换为净化后的值继续处理。
  void _sanitizeRequestBody(HttpRequest req, Context context) {
    try {
      XssConfigure xss = this.application.applicationContext.configuration.securityConfigure?.xssConfigure;
      if (xss == null || xss.enabled != true) {
        return;
      }
      Map data = context.request?.data;
      if (data == null || data.isEmpty) {
        return;
      }
      Map sanitized = XssBodySanitizer.sanitize(
        data,
        blockRequest: xss.blockRequest == true,
        protectedContentTypes: xss.protectedContentTypes,
        contentType: req.headers.contentType,
      );
      if (!identical(sanitized, data)) {
        context.request.data = sanitized;
      }
    } catch (e) {
      // 过滤本身的异常不能让请求静默放行：XSS 命中要冒到外层映射成 400
      if (e is XssDetectedException) {
        rethrow;
      }
      print('XSS body sanitize error: $e');
    }
  }

  // response中间件
  Future<Context> handleWithMiddleware(Context context, MiddlewareType type, Function onFinished, Function onError) async {
    // 中间件按 `onFinished()` / `onError(e, s)` 无参风格调用，这里做一次适配
    Function finish = () async {
      if (onFinished == null) return context;
      return await Function.apply(onFinished, [context]);
    };
    Function fail = (dynamic error, [StackTrace stackTrace]) async {
      if (onError == null) return context;
      return await Function.apply(onError, [context, error], {#stackTrace: stackTrace});
    };
    // 按优先级排序，值越大优先级越高
    List<Middleware> sortedMiddlewares = this.application.middleWares
        .where((Middleware middleware) => middleware.type == type)
        .toList()
        ..sort((a, b) => b.priority.compareTo(a.priority));
    
    for (Middleware middleware in sortedMiddlewares) {
      try {
        await middleware.handle(context, finish, fail);
      } catch (e, stackTrace) {
        print('Middleware error (${middleware.name ?? middleware.runtimeType}): $e');
        print('Stack trace: $stackTrace');
        
        // 调用错误处理函数
        try {
          await fail(e, stackTrace);
        } catch (errorHandlingError) {
          print('Error handling error: $errorHandlingError');
        }
        
        // 可以选择是否继续执行其他中间件
        // 这里选择继续执行，因为一个中间件的错误不应该影响其他中间件
      }
    }
    return context;
  }

  // 匹配路由，并处理请求
  Future<Context> applyRouter(Context context, HttpRequest req) async {
    // 静态资源优先于路由匹配，命中后直接完成响应
    if (await StaticResourceHandler.handle(req, this.application.staticResources)) {
      return context;
    }
    // 匹配路由；未命中时交给 404 处理器，而不是当成服务端异常
    Router router;
    try {
      router = await RouterHelper.matchRouter(req, this.application.routers);
    } on RouterNotFoundException {
      router = null;
    }
    if (router != null) {
      // 设置当前请求上下文的路由
      context.setRouter(router);
      router.context = context;
      // 处理路由请求
      await this.handleRouter(router, context, req);
    } else {
      // 路径存在但方法不支持时返回 405，并给出 Allow 头；路径也不存在才是 404
      List<String> allowedMethods = await RouterHelper.allowedMethods(req, this.application.routers);
      if (allowedMethods.isNotEmpty && allowedMethods.indexOf(req.method.toUpperCase()) == -1) {
        await this._writeErrorResponse(
            context,
            HttpStatus.methodNotAllowed,
            'Method Not Allowed',
            headers: {'Allow': allowedMethods.join(', ')});
      } else {
        await this.application.handlers[HttpStatus.notFound].handle(context);
      }
    }
    return context;
  }

  /// 直接把一个错误写进响应（用于框架层面的语义错误，例如 405 / 413 / 503）。
  Future<dynamic> _writeErrorResponse(Context context, int status, String message,
      {Map<String, String> headers, Map<String, dynamic> details}) async {
    HttpResponse res = context?.response?.res;
    if (res == null) return null;
    if (context.response.committed) return res;
    await this._writeErrorToResponse(res, status, message, headers: headers, details: details);
    context.response.committed = true;
    return res;
  }

  /// 写入错误响应（不依赖上下文，供请求入口阶段使用）。
  Future<dynamic> _writeErrorToResponse(HttpResponse res, int status, String message,
      {Map<String, String> headers, Map<String, dynamic> details}) async {
    if (res == null) return null;
    try {
      res.statusCode = status;
      res.headers.contentType = ContentType.json;
      if (headers != null) {
        headers.forEach((String name, String value) {
          res.headers.set(name, value);
        });
      }
      Map<String, dynamic> payload = <String, dynamic>{'status': status, 'error': message};
      if (details != null) {
        payload.addAll(details);
      }
      res.write(jsonEncode(payload));
    } catch (e) {
      // 响应可能已写出头部，此时只能放弃
      print('Error writing $status response: $e');
    }
    return res;
  }

  /// 按 `Content-Length` 预检请求体大小，超限时直接写 `413`。
  ///
  /// 返回 `true` 表示请求已被拒绝，调用方不应继续处理。
  Future<bool> _rejectOversizedBody(HttpRequest req, HttpResponse res) async {
    int limit = this.application.applicationContext.configuration.serverConfigure?.maxRequestBodySize;
    if (limit == null || limit <= 0) return false;
    int declaredLength = req.contentLength;
    if (declaredLength == null || declaredLength <= limit) return false;
    await this._writeErrorToResponse(res, HttpStatus.requestEntityTooLarge, 'Payload Too Large',
        headers: {'Connection': 'close'});
    return true;
  }

  // 路由处理，响应请求
  Future<Context> handleRouter(Router router, Context context, HttpRequest req) async {
    Connection connection = null;
    try {
      // 获取路由连接
      connection = await _routerConnectionPool.acquireConnection();
      
      // 处理路由请求
      await this._applyRouterChain(router, router);
      List positionArguments = await this._applyReflectParams(router, context);
      dynamic result = await this._applyHandler(router, positionArguments);
      // 分组中间件或处理器已经自己写出响应（例如 401），不要再用处理结果覆盖
      if (context.response.committed) {
        return context;
      }
      // 如果执行的结果是一个重定向
      if (result is Redirect) {
        await this._applyRedirect(router, context, result, req);
      } else {
        await this._applyConvertResult(router, result, context);
        await this._applyWrite(router, context);
      }
    } on SocketException catch (e, s) {
      print('Router handling SocketException: $e');
      print('Stack trace: $s');
      // 客户端断开或被对端重置：明确返回 503，而不是让连接悬空
      await this._writeErrorResponse(context, HttpStatus.serviceUnavailable, 'Service Unavailable');
    } on ConnectionPoolTimeoutException catch (e, s) {
      // 并发已满且排队超时：是可重试的容量问题，必须是 503
      print('Router handling ConnectionPoolTimeoutException: $e');
      print('Stack trace: $s');
      await this._writeErrorResponse(
          context, HttpStatus.serviceUnavailable, 'Service Unavailable', headers: {'Retry-After': '1'});
    } on PayloadTooLargeException catch (e, s) {
      // 路由处理过程中才读到完整请求体（分块传输），超出上限时同样返回 413
      print('Router handling PayloadTooLargeException: $e');
      await this._writeErrorResponse(context, HttpStatus.requestEntityTooLarge, 'Payload Too Large',
          headers: {'Connection': 'close'});
    } on TimeoutException catch (e, s) {
      print('Router handling TimeoutException: $e');
      print('Stack trace: $s');
      // 处理超时异常
      await this._writeErrorResponse(context, HttpStatus.gatewayTimeout, 'Gateway Timeout');
    } on ValidationException catch (e, s) {
      // 参数校验失败：400 + 字段级明细（放在通用 catch 之前，避免被兜成 500）
      await this._writeErrorResponse(context, HttpStatus.badRequest, 'Bad Request',
          details: {'errors': e.errors});
    } catch (e, s) {
      // 交给全局异常处理器（默认 500 + JSON），保证请求一定拿到响应
      await ErrorHandler.instance().handle(req, context.response.res, e, s);
      context.response.committed = true;
      try {
        this.application.trigger(ApplicationListenerType.ERROR, [e, s]);
      } catch (triggerError) {
        print('Error triggering ERROR listener: $triggerError');
      }
    } finally {
      // 释放连接
      if (connection != null) {
        _routerConnectionPool.releaseConnection(connection);
      }
    }
    return context;
  }

  Future _applyRouterChain(Router router, Router next) async {
    router.chain.nextRouter(next);
  }

  Future _applyHandler(Router router, List positionArguments) async {
    router.state.stage = RouterStage.AFTER_APPLY_HANDLER;
    // 等待结果处理完成
    dynamic result;
    dynamic handler = Function.apply(router.handle, positionArguments);
    if (router.timeout != null && router.timeout.timeoutValue > Duration(milliseconds: 0)) {
      result = await handleRouterTimeout(router, handler);
    } else {
      result = await handler;
    }
    router.state.stage = RouterStage.AFTER_APPLY_HANDLER;
    return result;
  }

  Future _applyReflectParams(Router router, Context context) async {
    router.state.stage = RouterStage.BEFORE_REFLECT_PARAMS;
    // 通过反射获取当前请求处理函数上定义的路径参数
    List<dynamic> reflectedParameters = await RouterHelper.listParameters(router);
    // 合并参数
    List positionArguments = List()..addAll([context, context.request.req, context.response.res])..addAll(reflectedParameters);
    router.state.stage = RouterStage.AFTER_REFLECT_PARAMS;
    return positionArguments;
  }

  Future _applyConvertResult(Router router, dynamic result, Context context) async {
    router.state.stage = RouterStage.BEFORE_CONVERT_RESULT;
    ResponseEntry responseEntry = ResponseEntry.from(result);
    // 将执行结果赋值给上线文的响应
    context.response.responseEntry = responseEntry;
    // 转换后的而结果，类型为String
    dynamic convertedResult = await router.convert(responseEntry);
    responseEntry.convertedResult = convertedResult;
    // 写出前执行响应处理器（压缩、加响应头、访问日志等）
    await this._applyResponseProcessors(context);
    router.state.stage = RouterStage.AFTER_CONVERT_RESULT;
  }

  Future _applyResponseProcessors(Context context) async {
    List<ResponseProcessor> processors = this.application.responseProcessors;
    if (processors == null || processors.isEmpty) {
      return;
    }
    for (ResponseProcessor processor in processors) {
      if (context.response.committed) {
        break;
      }
      try {
        await processor.process(context);
      } catch (e, s) {
        print('Response processor error (${processor.name}): $e');
        print('Stack trace: $s');
      }
    }
  }

  Future _applyRedirect(Router router, Context context, Redirect redirect, HttpRequest req) async {
    router.state.stage = RouterStage.BEFORE_REDIRECT;
    // 根据重定向匹配路由并执行
    await this.handleRedirect(context, redirect, req);
    router.state.stage = RouterStage.AFTER_REDIRECT;
  }

  Future _applyWrite(Router router, Context context) async {
    router.state.stage = RouterStage.BEFORE_WRITE;
    // 写response,完成请求
    await router.write(context);
    router.state.stage = RouterStage.AFTER_WRITE;
  }

  // 处理重定向
  Future<Context> handleRedirect(Context context, Redirect redirect, HttpRequest req) async {
    // 根据重定向的地址匹配路由
    Router router = await RouterHelper.matchRedirect(redirect, this.application.routers);
    await this._applyRouterChain(context.router, router);
    if (router != null) {
      router.mergePathVariables(redirect.isName ? redirect.pathVariables : RouterHelper.applyPathVariables(router.path, redirect.path));
      // 根据参数构建请求地址，此地址不是从request.uri.path取到的
      router.requestUri = RouterHelper.reBuildPathByVariables(router);
      // 重新设置请求上下文的路由
      context.setRouter(router);
      // 合并当前请求上下文中的attributes数据
      context.mergeAttributes(redirect.attributes);
      // 处理路由请求
      return this.handleRouter(router, context, req);
    } else {
      throw Exception('redirect ${redirect.address} not found.');
    }
  }

  // 路由处理超时
  Future<dynamic> handleRouterTimeout(Router router, Future task) async {
    RequestTimeout requestTimeout = router.timeout;
    return AsyncHelper.timeout(requestTimeout.timeoutValue, task, requestTimeout.timeoutResult);
  }
}
