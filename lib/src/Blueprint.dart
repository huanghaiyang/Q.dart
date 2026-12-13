import 'dart:io';

import 'package:Q/Q.dart';

/// Blueprint类，用于组织相关路由，类似Flask的Blueprint
/// 可以为一组路由设置共同的前缀
class Blueprint {
  /// Blueprint的名称
  final String name;
  
  /// 路由前缀
  final String prefix;
  
  /// 注册的路由列表
  final List<Router> _routers = [];

  /// 分组级中间件（只在本组路由命中后执行）
  final List<Middleware> _middlewares = <Middleware>[];

  static const String _RESULT_ATTRIBUTE = 'q.blueprint.result';
  
  /// 创建一个Blueprint
  /// [name] Blueprint的名称
  /// [prefix] 路由前缀，默认为空字符串
  Blueprint(this.name, {this.prefix = ''});
  
  /// 注册GET路由
  Router get(String path, RouterHandleFunction handle, {
    Map pathVariables,
    ContentType produceType,
    AbstractHttpMessageConverter converter,
    HandlerAdapter handlerAdapter,
    String name}) {
    return _addRoute(HttpMethod.GET, path, handle, 
        pathVariables: pathVariables, 
        produceType: produceType, 
        converter: converter, 
        handlerAdapter: handlerAdapter, 
        name: name);
  }
  
  /// 注册POST路由
  Router post(String path, RouterHandleFunction handle, {
    Map pathVariables,
    ContentType produceType,
    AbstractHttpMessageConverter converter,
    HandlerAdapter handlerAdapter,
    String name}) {
    return _addRoute(HttpMethod.POST, path, handle, 
        pathVariables: pathVariables, 
        produceType: produceType, 
        converter: converter, 
        handlerAdapter: handlerAdapter, 
        name: name);
  }
  
  /// 注册PUT路由
  Router put(String path, RouterHandleFunction handle, {
    Map pathVariables,
    ContentType produceType,
    AbstractHttpMessageConverter converter,
    HandlerAdapter handlerAdapter,
    String name}) {
    return _addRoute(HttpMethod.PUT, path, handle, 
        pathVariables: pathVariables, 
        produceType: produceType, 
        converter: converter, 
        handlerAdapter: handlerAdapter, 
        name: name);
  }
  
  /// 注册DELETE路由
  Router delete(String path, RouterHandleFunction handle, {
    Map pathVariables,
    ContentType produceType,
    AbstractHttpMessageConverter converter,
    HandlerAdapter handlerAdapter,
    String name}) {
    return _addRoute(HttpMethod.DELETE, path, handle, 
        pathVariables: pathVariables, 
        produceType: produceType, 
        converter: converter, 
        handlerAdapter: handlerAdapter, 
        name: name);
  }
  
  /// 注册PATCH路由
  Router patch(String path, RouterHandleFunction handle, {
    Map pathVariables,
    ContentType produceType,
    AbstractHttpMessageConverter converter,
    HandlerAdapter handlerAdapter,
    String name}) {
    return _addRoute(HttpMethod.PATCH, path, handle, 
        pathVariables: pathVariables, 
        produceType: produceType, 
        converter: converter, 
        handlerAdapter: handlerAdapter, 
        name: name);
  }
  
  /// 添加路由的内部方法
  Router _addRoute(HttpMethod method, String path, RouterHandleFunction handle, {
    Map pathVariables,
    ContentType produceType,
    AbstractHttpMessageConverter converter,
    HandlerAdapter handlerAdapter,
    String name}) {
    // 构建完整的路径，添加前缀
    String fullPath = _buildFullPath(prefix, path);

    // 创建路由（带中间件时先包一层，只在命中本组路由时执行）
    Router router = Router(fullPath, method, _wrap(handle),
        pathVariables: pathVariables,
        produceType: produceType,
        converter: converter,
        handlerAdapter: handlerAdapter,
        name: name);
    
    // 添加到路由列表
    _routers.add(router);
    
    return router;
  }

  /// 为一组路由追加中间件（Flask 风格 `api.use(AuthMiddleware())`）
  ///
  /// 这些中间件只在本组路由命中后执行，按加入顺序由外向内包裹：
  /// 第一个加入的最先进入、最后退出。中间件里 `onFinished()` 不会执行业务处理，
  /// 它只负责进入下一层；要短路就在中间件里直接写响应并置 `committed = true`。
  Blueprint use(Middleware middleware) {
    if (middleware != null && !_middlewares.contains(middleware)) {
      _middlewares.add(middleware);
    }
    return this;
  }

  /// 为这组路由追加多个中间件
  Blueprint useAll(Iterable<Middleware> middlewares) {
    if (middlewares != null) {
      middlewares.forEach(use);
    }
    return this;
  }

  /// 当前分组的中间件
  List<Middleware> get middlewares => List.unmodifiable(_middlewares);

  /// 包装处理器：把分组中间件串成一条链，链尾才是真正的业务处理器
  RouterHandleFunction _wrap(RouterHandleFunction inner) {
    if (_middlewares.isEmpty) {
      return inner;
    }
    List<Middleware> chain = List<Middleware>.from(_middlewares)
      ..sort((Middleware a, Middleware b) => b.priority.compareTo(a.priority));

    return (Context context, [HttpRequest req, HttpResponse res]) async {
      context.setAttribute(_RESULT_ATTRIBUTE, null);

      Future<Context> terminal() async {
        dynamic result = await inner(context, req, res);
        context.setAttribute(_RESULT_ATTRIBUTE, result);
        return context;
      }

      Future<Context> invoke(int index) async {
        if (index >= chain.length) {
          return await terminal();
        }
        Middleware middleware = chain[index];
        Function next = () => invoke(index + 1);
        Function fail = (dynamic error, [StackTrace stackTrace]) async {
          // 交给外层统一处理：抛出后由 handleRouter 的 catch 映射状态码
          if (error is Error) {
            throw error;
          }
          throw error;
        };
        return await middleware.handle(context, next, fail);
      }

      await invoke(0);
      Attribute attribute = context.getAttribute(_RESULT_ATTRIBUTE);
      dynamic result = attribute == null ? null : attribute.value;
      // 中间件短路时没有调用业务处理器：把中间件写进响应的 body 当成处理结果，
      // 交给框架正常走状态码/内容类型/写出流程。
      if (result == null) {
        result = context.response.body;
      }
      return result;
    };
  }
  
  /// 构建完整的路径
  String _buildFullPath(String prefix, String path) {
    if (prefix.isEmpty) {
      return path;
    }
    
    // 确保前缀以/开头
    if (!prefix.startsWith('/')) {
      prefix = '/$prefix';
    }
    
    // 确保路径以/开头
    if (!path.startsWith('/')) {
      path = '/$path';
    }
    
    // 移除前缀末尾的/（如果有）
    if (prefix.endsWith('/') && prefix.length > 1) {
      prefix = prefix.substring(0, prefix.length - 1);
    }
    
    return '$prefix$path';
  }
  
  /// 获取注册的路由列表
  List<Router> get routers => List.unmodifiable(_routers);
}
