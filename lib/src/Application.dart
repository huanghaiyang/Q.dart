import 'dart:async';
import 'dart:io';
import 'dart:mirrors';

import 'package:Q/Q.dart';
import 'package:Q/src/Middleware.dart';
import 'package:Q/src/aware/MiddlewareAware.dart';
import 'package:Q/src/container/BeanDefinition.dart';
import 'package:Q/src/container/ComponentScanner.dart';
import 'package:Q/src/container/DefaultBeanContainer.dart';
import 'package:Q/src/container/PropertyResolver.dart';
import 'package:Q/src/event/ApplicationEvent.dart';
import 'package:Q/src/event/EventBus.dart';
import 'package:Q/src/module/ModuleDefinition.dart';
import 'package:Q/src/module/ModuleRegistry.dart';

abstract class Application extends CloseableAware
    with
        RouteAware<Router>,
        SimplifyRouteAware<Router>,
        ResourceAware<String, Resource>,
        InterceptorRegistryAware<AbstractInterceptor>,
        HttpRequestResolverAware<AbstractResolver, Request, ResolverType>,
        HttpResponseConverterAware<ContentType, AbstractHttpMessageConverter>,
        HttpRequestHandlerAware<int, HandlerAdapter>,
        ApplicationContextAware<ApplicationContext>,
        ApplicationListenerAware<AbstractListener, ApplicationListenerType, List>,
        HttpRequestContextAware<Context>,
        ApplicationHttpServerAware,
        ApplicationArgumentsParsedAware<List<String>, List<String>>,
        MiddlewareAware<Middleware> {
  factory Application() => _Application.instance();

  factory Application.instance() => _Application.instance();

  static ApplicationContext getApplicationContext() {
    return Application.instance().applicationContext;
  }

  static List<Router> getRouters() {
    return List.unmodifiable(Application.instance().routers);
  }

  static List<Middleware> getMiddleWares() {
    return List.unmodifiable(Application.instance().middleWares);
  }

  List<Middleware> get middleWares;

  List<Router> get routers;

  Map<int, HandlerAdapter> get handlers;

  Map<ContentType, AbstractHttpMessageConverter> get converters;

  List<Resource> get resources;

  Map<ResolverType, AbstractResolver> get resolvers;

  HttpRequestInterceptorChain get httpRequestInterceptorChain;

  set httpRequestInterceptorChain(HttpRequestInterceptorChain httpRequestInterceptorChain);

  // 静态资源映射
  List<StaticResource> get staticResources;

  // 响应处理器（压缩、响应头、访问日志等写前处理）
  List<ResponseProcessor> get responseProcessors;

  void addResponseProcessor(ResponseProcessor processor);

  // 注册静态资源映射：把 url 前缀映射到本地目录
  void serveStatic(String pattern, String directory, {int cacheSeconds = 0});

  // 注册全局异常处理器
  void onException(ExceptionHandlerCallback callback);

  // 注册健康检查（GET healthPath）与指标（GET metricsPath）
  void enableObservability({
    String healthPath,
    String metricsPath,
    bool exposeMetrics,
    Map<String, Future<bool> Function()> checks,
  });

  /// 关闭应用；[drainTimeout] 为等待在途请求结束的最长时间
  @override
  Future<dynamic> close({Duration drainTimeout});

  /// 注册 WebSocket 端点（支持 `/ws` 精确匹配与 `/ws/*` 前缀匹配）
  void webSocket(String path, WebSocketConnectHandler handler);

  /// 注册 OpenAPI 文档端点（默认 `GET /openapi.json`）
  void enableOpenApi({String path, Map<String, dynamic> info, List<Map<String, dynamic>> servers, String accessToken});

  dynamic getDelegate(Type delegateType);

  void init();
  
  void registerBlueprint(Blueprint blueprint);

  /// 应用级 IoC 容器（首次访问时创建）
  DefaultBeanContainer get beanContainer;

  /// 应用级事件总线
  EventBus get eventBus;

  /// 模块注册表
  ModuleRegistry get moduleRegistry;

  /// 设置一个配置属性，供 `@ConfigValue` 注入
  void setProperty(String key, dynamic value);

  /// 从容器取 Bean（`String` 名称或 `Type` 类型）
  dynamic getBean(dynamic key, {bool required = true});

  /// 注册现成实例到容器
  void registerBean(dynamic instance, {String name, Type type, bool primary, int order});

  /// 发布事件
  void publishEvent(ApplicationEvent event);

  /// 注册模块
  void registerModule(ModuleDefinition module);

  /// 扫描给定库中的组件并注册（不启动模块）
  List<BeanDefinition> scanComponents(List<LibraryMirror> libraries);

  /// 注册「初始化完成」回调（按注册顺序在 init 末尾同步执行）
  void onReady(void Function() callback);
}

class _Application implements Application, MiddlewareAware<Middleware> {
  _Application._();

  // 单例模式实现
  static _Application _instance;
  static _Application instance() {
    if (_instance == null) {
      _instance = _Application._();
    }
    return _instance;
  }

  ApplicationContext applicationContext_;

  ApplicationInitializer applicationInitializer_;

  // 中间件
  List<Middleware> middleWares_;

  // 路由
  List<Router> routers_;

  // default handlers
  Map<int, HandlerAdapter> handlers_;

  // 转换器
  Map<ContentType, AbstractHttpMessageConverter> converters_;

  // 资源
  List<Resource> resources_;

  // 静态资源映射（在 init 之前注册也能保留）
  List<StaticResource> staticResources_ = List();

  // 响应处理器（在 init 之前注册也能保留）
  List<ResponseProcessor> responseProcessors_ = List();

  // 请求解析器
  Map<ResolverType, AbstractResolver> resolvers_;

  HttpRequestInterceptorChain httpRequestInterceptorChain_;

  HttpRequestLifecycleDelegate httpRequestLifecycleDelegate;

  ApplicationLifecycleDelegate applicationLifecycleDelegate;

  ApplicationSimplifyRouteDelegate applicationSimplifyRouteDelegate;

  ApplicationResourceDelegate applicationResourceDelegate;

  ApplicationRouteDelegate applicationRouteDelegate;

  ApplicationClosableDelegate applicationClosableDelegate;

  ApplicationLifecycleListener applicationLifecycleListener;
  
  // 临时存储监听器，在init()方法调用时添加
  List<AbstractListener> pendingListeners;

  HttpRequestContextDelegate httpRequestContextDelegate;

  HttpRequestHandlerDelegate httpRequestHandlerDelegate;

  HttpResponseConverterDelegate httpResponseConverterDelegate;

  ApplicationHttpServerDelegate applicationHttpServerDelegate;

  HttpRequestResolverDelegate httpRequestResolverDelegate;

  ApplicationInterceptorRegistryDelegate applicationInterceptorRegistryDelegate;

  ApplicationArgumentsParsedDelegate applicationArgumentsParsedDelegate;

  // ---- 架构层：容器 / 事件 / 模块 ----
  DefaultBeanContainer beanContainer_;

  EventBus eventBus_;

  ModuleRegistry moduleRegistry_;

  ComponentScanner componentScanner_;

  /// `@ConfigValue` 的数据源；应用层显式 setProperty 写入这里
  final Map<String, dynamic> properties_ = <String, dynamic>{};

  final List<void Function()> readyCallbacks_ = <void Function()>[];

  @override
  DefaultBeanContainer get beanContainer {
    if (beanContainer_ == null) {
      beanContainer_ = DefaultBeanContainer(propertyResolver: MapPropertyResolver(properties_));
    }
    return beanContainer_;
  }

  @override
  EventBus get eventBus {
    if (eventBus_ == null) {
      eventBus_ = EventBus();
    }
    return eventBus_;
  }

  @override
  ModuleRegistry get moduleRegistry {
    if (moduleRegistry_ == null) {
      componentScanner_ ??= ComponentScanner();
      moduleRegistry_ = ModuleRegistry(
        container: beanContainer,
        scanner: componentScanner_,
        eventBus: eventBus,
      );
    }
    return moduleRegistry_;
  }

  @override
  void setProperty(String key, dynamic value) {
    if (key == null || key.isEmpty) {
      return;
    }
    properties_[key] = value;
  }

  @override
  dynamic getBean(dynamic key, {bool required = true}) {
    return beanContainer.getBean(key, required: required);
  }

  @override
  void registerBean(dynamic instance, {String name, Type type, bool primary, int order}) {
    beanContainer.registerBeanInstance(
      instance,
      name: name,
      type: type,
      primary: primary == true,
      order: order ?? 0,
    );
  }

  @override
  void publishEvent(ApplicationEvent event) {
    eventBus.publish(event);
  }

  @override
  void registerModule(ModuleDefinition module) {
    moduleRegistry.register(module);
  }

  @override
  List<BeanDefinition> scanComponents(List<LibraryMirror> libraries) {
    componentScanner_ ??= ComponentScanner();
    List<BeanDefinition> definitions = componentScanner_.scanLibraries(libraries);
    for (BeanDefinition definition in definitions) {
      if (!beanContainer.containsBean(definition.name)) {
        beanContainer.registerDefinition(definition);
      }
    }
    return definitions;
  }

  @override
  void onReady(void Function() callback) {
    if (callback != null) {
      readyCallbacks_.add(callback);
    }
  }

  @override
  Future<void> init() async {
    // 保存现有的监听器（init 可能被多次调用，注册过的监听器不能丢）
    List<AbstractListener> existingListeners = pendingListeners ?? [];
    // 中间件同理：init 之前 use() 的中间件要保留
    List<Middleware> existingMiddleWares = this.middleWares_ ?? [];

    this.middleWares_ = List();
    this.routers_ = List();
    this.handlers_ = Map();
    this.converters_ = Map();
    this.resolvers_ = Map();
    this.pendingListeners = existingListeners;

    applicationInitializer_ = ApplicationInitializer(this);
    applicationLifecycleDelegate = ApplicationLifecycleDelegate(this);
    applicationRouteDelegate = ApplicationRouteDelegate(this);
    applicationSimplifyRouteDelegate = ApplicationSimplifyRouteDelegate(this);
    applicationResourceDelegate = ApplicationResourceDelegate(this);
    applicationClosableDelegate = ApplicationClosableDelegate(this);
    applicationLifecycleListener = ApplicationLifecycleListener(this);
    
    // 添加所有临时存储的监听器
    for (AbstractListener listener in existingListeners) {
      applicationLifecycleListener.addListener(listener);
    }

    // 恢复 init 之前注册的中间件
    for (Middleware middleware in existingMiddleWares) {
      if (!this.middleWares_.contains(middleware)) {
        this.middleWares_.add(middleware);
      }
    }
    
    httpRequestLifecycleDelegate = HttpRequestLifecycleDelegate(this);
    httpRequestContextDelegate = HttpRequestContextDelegate(this);
    httpRequestHandlerDelegate = HttpRequestHandlerDelegate(this);
    httpResponseConverterDelegate = HttpResponseConverterDelegate(this);
    applicationHttpServerDelegate = ApplicationHttpServerDelegate(this);
    httpRequestResolverDelegate = HttpRequestResolverDelegate(this);
    applicationInterceptorRegistryDelegate = ApplicationInterceptorRegistryDelegate(this);

    await this.applicationInitializer_.init();

    // 初始化完成：先跑注册的回调，再广播就绪事件。
    // 回调异常不阻断启动，但要能看到是哪一个失败
    for (void Function() callback in readyCallbacks_) {
      try {
        callback();
      } catch (e, stack) {
        print('onReady 回调执行失败：$e\n$stack');
      }
    }
    if (eventBus_ != null) {
      eventBus_.publishQuietly(ApplicationReadyEvent(source: this));
    }
  }

  // ip/端口监听
  @override
  void listen(int port, {InternetAddress internetAddress}) async =>
      applicationHttpServerDelegate.listen(port, internetAddress: internetAddress);

  // 加入一个中间件
  @override
  void use(Middleware middleware) {
    if (middleware != null) {
      this.middleWares_.add(middleware);
    }
  }

  // 使用中间件配置添加中间件
  @override
  void useWithConfig(Middleware middleware, {
    int priority,
    String name,
    String group,
    MiddlewareType type,
  }) {
    if (middleware != null) {
      // 覆盖中间件的属性
      if (priority != null) {
        middleware.priority = priority;
      }
      if (name != null) {
        middleware.name = name;
      }
      if (group != null) {
        middleware.group = group;
      }
      if (type != null) {
        middleware.type = type;
      }
      this.middleWares_.add(middleware);
    }
  }

  // 批量添加中间件
  @override
  void useAll(Iterable<Middleware> middlewares) {
    if (middlewares != null) {
      this.middleWares_.addAll(middlewares);
    }
  }

  // 按分组获取中间件
  @override
  List<Middleware> getMiddlewaresByGroup(String group) {
    return this.middleWares_.where((middleware) => middleware.group == group).toList();
  }

  // 按分组移除中间件
  @override
  void removeMiddlewaresByGroup(String group) {
    this.middleWares_.removeWhere((middleware) => middleware.group == group);
  }

  // 按名称获取中间件
  @override
  Middleware getMiddlewareByName(String name) {
    return this.middleWares_.firstWhere((middleware) => middleware.name == name, orElse: () => null);
  }

  // 按名称移除中间件
  @override
  void removeMiddlewareByName(String name) {
    this.middleWares_.removeWhere((middleware) => middleware.name == name);
  }

  // 按类型获取中间件
  @override
  List<Middleware> getMiddlewaresByType(MiddlewareType type) {
    return this.middleWares_.where((middleware) => middleware.type == type).toList();
  }

  // 移除所有中间件
  @override
  void clearMiddlewares() {
    this.middleWares_.clear();
  }

  @override
  void addResolver(ResolverType type, AbstractResolver resolver) {
    if (type != null && resolver != null) {
      httpRequestResolverDelegate.addResolver(type, resolver);
    }
  }

  // 匹配请求的content-type
  @override
  Future<AbstractResolver> matchResolver(HttpRequest req) => httpRequestResolverDelegate.matchResolver(req);

  // 预处理请求
  @override
  Future<Request> resolveRequest(HttpRequest req) => httpRequestResolverDelegate.resolveRequest(req);

  @override
  void addHandler(int httpStatus, HandlerAdapter handlerAdapter) {
    if (httpStatus != null && handlerAdapter != null) {
      httpRequestHandlerDelegate.addHandler(httpStatus, handlerAdapter);
    }
  }

  // 替换内置默认的handler
  @override
  void replaceHandler(int httpStatus, HandlerAdapter handlerAdapter) {
    if (httpStatus != null && handlerAdapter != null) {
      httpRequestHandlerDelegate.replaceHandler(httpStatus, handlerAdapter);
    }
  }

  // 替换内置转换器
  @override
  void replaceConverter(ContentType type, AbstractHttpMessageConverter converter) {
    if (type != null && converter != null) {
      httpResponseConverterDelegate.replaceConverter(type, converter);
    }
  }

  @override
  void addConverter(ContentType type, AbstractHttpMessageConverter converter) {
    if (type != null && converter != null) {
      httpResponseConverterDelegate.addConverter(type, converter);
    }
  }

  // 拦截器注册
  @override
  void registryInterceptor(AbstractInterceptor interceptor) {
    if (interceptor != null) {
      applicationInterceptorRegistryDelegate.registryInterceptor(interceptor);
    }
  }

  // 注册多个拦截器
  @override
  void registryInterceptors(Iterable<AbstractInterceptor> interceptors) {
    if (interceptors != null) {
      applicationInterceptorRegistryDelegate.registryInterceptors(interceptors);
    }
  }

  @override
  Map<ResolverType, AbstractResolver> get resolvers {
    return this.resolvers_;
  }

  @override
  List<Resource> get resources {
    return this.resources_;
  }

  @override
  List<StaticResource> get staticResources {
    return this.staticResources_;
  }

  // 注册静态资源映射
  @override
  void serveStatic(String pattern, String directory, {int cacheSeconds = 0}) {
    this.staticResources_.add(StaticResource(pattern, directory, cacheSeconds: cacheSeconds));
  }

  // 注册全局异常处理器
  @override
  void onException(ExceptionHandlerCallback callback) => ErrorHandler.instance().register(callback);

  // 注册健康检查与指标路由
  @override
  void enableObservability({
    String healthPath = '/health',
    String metricsPath = '/metrics',
    bool exposeMetrics = true,
    Map<String, Future<bool> Function()> checks = const <String, Future<bool> Function()>{},
    String accessToken,
  }) {
    ObservabilityHandler.instance(
      healthPath: healthPath,
      metricsPath: metricsPath,
      exposeMetrics: exposeMetrics,
      checks: checks,
      accessToken: accessToken,
    ).register(this);
  }

  // 注册 WebSocket 端点
  @override
  void webSocket(String path, WebSocketConnectHandler handler) {
    WebSocketRegistry.instance.register(path, handler);
  }

  // 注册 OpenAPI 文档端点
  @override
  void enableOpenApi({String path = '/openapi.json', Map<String, dynamic> info, List<Map<String, dynamic>> servers, String accessToken}) {
    this.get(path, (Context context, [HttpRequest req, HttpResponse res]) async {
      // 文档会暴露全部路由、参数与数据模型，生产环境应加 token 或交给鉴权中间件
      if (accessToken != null && accessToken.isNotEmpty) {
        String provided = req == null ? null : req.headers.value(HttpHeaders.authorizationHeader);
        if (provided != null && provided.toLowerCase().startsWith('bearer ')) {
          provided = provided.substring(7).trim();
        }
        if (provided == null || !SecurityUtils.secureCompare(provided, accessToken)) {
          if (context != null && context.response != null) {
            context.response.statusCode = HttpStatus.unauthorized;
          }
          return <String, dynamic>{'status': HttpStatus.unauthorized, 'error': 'Unauthorized'};
        }
      }
      return OpenApiGenerator.generate(
        this.routers,
        info: info,
        servers: servers,
      );
    });
  }

  @override
  List<ResponseProcessor> get responseProcessors {
    return this.responseProcessors_;
  }

  @override
  void addResponseProcessor(ResponseProcessor processor) {
    if (processor == null) {
      return;
    }
    this.responseProcessors_.removeWhere((ResponseProcessor item) => item.name == processor.name);
    this.responseProcessors_.add(processor);
    this.responseProcessors_.sort((ResponseProcessor a, ResponseProcessor b) => b.order.compareTo(a.order));
  }

  @override
  Map<ContentType, AbstractHttpMessageConverter> get converters {
    return this.converters_;
  }

  @override
  Map<int, HandlerAdapter> get handlers {
    return this.handlers_;
  }

  @override
  List<Router> get routers {
    return this.routers_;
  }

  @override
  List<Middleware> get middleWares {
    return this.middleWares_;
  }
  
  /// 注册Blueprint
  void registerBlueprint(Blueprint blueprint) {
    if (blueprint != null) {
      // 注册Blueprint中的所有路由
      routes(blueprint.routers);
    }
  }
  
  /// 注册多个Blueprint
  void registerBlueprints(Iterable<Blueprint> blueprints) {
    if (blueprints != null) {
      for (var blueprint in blueprints) {
        registerBlueprint(blueprint);
      }
    }
  }

  @override
  set applicationContext(ApplicationContext applicationContext) {
    this.applicationContext_ = applicationContext;
  }

  @override
  ApplicationContext get applicationContext {
    return this.applicationContext_;
  }

  @override
  HttpRequestInterceptorChain get httpRequestInterceptorChain {
    return httpRequestInterceptorChain_;
  }

  @override
  set httpRequestInterceptorChain(HttpRequestInterceptorChain httpRequestInterceptorChain) {
    this.httpRequestInterceptorChain_ = httpRequestInterceptorChain;
  }

  @override
  /// 关闭应用；[drainTimeout] 为等待在途请求结束的最长时间
  ///
  /// 顺序：广播关闭事件 → 停模块（逆序，先让业务停手）→ 停服务器并等
  /// 在途请求 → 销毁 Bean（逆序 @PreDestroy）→ 关事件总线。
  Future<dynamic> close({Duration drainTimeout = const Duration(seconds: 5)}) async {
    if (eventBus_ != null) {
      eventBus_.publishQuietly(ApplicationShutdownEvent(source: this));
    }
    if (moduleRegistry_ != null) {
      moduleRegistry_.stopAll();
    }

    dynamic result;
    if (applicationClosableDelegate != null) {
      result = await applicationClosableDelegate.close(drainTimeout: drainTimeout);
    }

    if (beanContainer_ != null) {
      beanContainer_.close();
    }
    if (eventBus_ != null) {
      eventBus_.publishQuietly(ContainerClosedEvent(source: this));
      eventBus_.close();
    }
    return result;
  }

  @override
  void route(Router t) {
    if (t != null) {
      applicationRouteDelegate.route(t);
    }
  }

  @override
  void routes(Iterable<Router> t) {
    if (t != null) {
      applicationRouteDelegate.routes(t);
    }
  }

  // 资源维护
  @override
  void resource(String pattern, Resource resource) {
    if (pattern != null && resource != null) {
      applicationResourceDelegate.resource(pattern, resource);
    }
  }

  @override
  Future<dynamic> flush(String pattern) {
    if (pattern != null) {
      return applicationResourceDelegate.flush(pattern);
    }
    return Future.value(null);
  }

  @override
  Router patch(String path, RouterHandleFunction handle,
          {Map pathVariables,
          ContentType produceType,
          AbstractHttpMessageConverter converter,
          HandlerAdapter handlerAdapter,
          String name}) {
    if (path != null && handle != null) {
      return this.applicationSimplifyRouteDelegate.patch(path, handle,
          pathVariables: pathVariables, produceType: produceType, converter: converter, handlerAdapter: handlerAdapter, name: name);
    }
    return null;
  }

  @override
  Router delete(String path, RouterHandleFunction handle,
          {Map pathVariables,
          ContentType produceType,
          AbstractHttpMessageConverter converter,
          HandlerAdapter handlerAdapter,
          String name}) {
    if (path != null && handle != null) {
      return this.applicationSimplifyRouteDelegate.delete(path, handle,
          pathVariables: pathVariables, produceType: produceType, converter: converter, handlerAdapter: handlerAdapter, name: name);
    }
    return null;
  }

  @override
  Router put(String path, RouterHandleFunction handle,
          {Map pathVariables,
          ContentType produceType,
          AbstractHttpMessageConverter converter,
          HandlerAdapter handlerAdapter,
          String name}) {
    if (path != null && handle != null) {
      return this.applicationSimplifyRouteDelegate.put(path, handle,
          pathVariables: pathVariables, produceType: produceType, converter: converter, handlerAdapter: handlerAdapter, name: name);
    }
    return null;
  }

  @override
  Router post(String path, RouterHandleFunction handle,
          {Map pathVariables,
          ContentType produceType,
          AbstractHttpMessageConverter converter,
          HandlerAdapter handlerAdapter,
          String name}) {
    if (path != null && handle != null) {
      return this.applicationSimplifyRouteDelegate.post(path, handle,
          pathVariables: pathVariables, produceType: produceType, converter: converter, handlerAdapter: handlerAdapter, name: name);
    }
    return null;
  }

  @override
  Router get(String path, RouterHandleFunction handle,
          {Map pathVariables,
          ContentType produceType,
          AbstractHttpMessageConverter converter,
          HandlerAdapter handlerAdapter,
          String name}) {
    if (path != null && handle != null) {
      return this.applicationSimplifyRouteDelegate.get(path, handle,
          pathVariables: pathVariables, produceType: produceType, converter: converter, handlerAdapter: handlerAdapter, name: name);
    }
    return null;
  }

  @override
  dynamic getDelegate(Type delegateType) {
    if (delegateType != null) {
      return ApplicationReflectHelper.getDelegate(delegateType, [
        applicationArgumentsParsedDelegate,
        httpRequestLifecycleDelegate,
        applicationLifecycleDelegate,
        applicationRouteDelegate,
        applicationSimplifyRouteDelegate,
        applicationResourceDelegate,
        applicationClosableDelegate,
        httpRequestLifecycleDelegate,
        httpRequestContextDelegate,
        httpRequestHandlerDelegate,
        httpResponseConverterDelegate,
        applicationHttpServerDelegate,
        httpRequestResolverDelegate,
        applicationInterceptorRegistryDelegate
      ]);
    }
    return null;
  }

  @override
  void addListener(AbstractListener listener) {
    if (listener == null) {
      return;
    }
    // 始终登记到 pendingListeners：init() 会重建 lifecycleListener，
    // 只往旧实例里加会导致监听器在重新 init 后丢失。
    if (pendingListeners == null) {
      pendingListeners = [];
    }
    if (!pendingListeners.contains(listener)) {
      pendingListeners.add(listener);
    }
    if (applicationLifecycleListener != null) {
      applicationLifecycleListener.addListener(listener);
    }
  }

  @override
  void trigger(ApplicationListenerType type, List payload) {
    if (type != null) {
      applicationLifecycleListener.trigger(type, payload);
    }
  }

  @override
  Future<Context> createContext(HttpRequest httpRequest, HttpResponse httpResponse, {HttpRequestInterceptorState interceptorState}) {
    if (httpRequest != null && httpResponse != null) {
      return httpRequestContextDelegate.createContext(httpRequest, httpResponse, interceptorState: interceptorState);
    }
    return Future.value(null);
  }

  @override
  void args(List<String> arguments) {
    applicationArgumentsParsedDelegate = ApplicationArgumentsParsedDelegate(this);
    if (arguments != null) {
      applicationArgumentsParsedDelegate.args(arguments);
    }
  }

  @override
  List<String> get arguments => applicationArgumentsParsedDelegate.arguments;

  @override
  List<String> get parsedArguments => applicationArgumentsParsedDelegate.parsedArguments;
}
