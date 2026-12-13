# Q.dart Framework

Q.dart 是一个基于 Dart 语言的高性能、安全的 Web 框架，提供了完整的 MVC 架构和丰富的安全功能。

## 特性

- **高性能**：基于 Dart 语言的异步特性，提供高性能的 HTTP 服务器
- **MVC 架构**：完整的 Model-View-Controller 架构
- **路由系统**：支持 RESTful API 和灵活的路由配置
- **中间件**：可扩展的中间件系统
- **安全功能**：CSRF 保护、XSS 防护、认证授权（JWT）、HTTPS 支持
- **数据库支持**：内置数据库连接池、ORM 支持、数据库迁移工具
- **配置管理**：YAML 配置文件和环境变量支持
- **国际化**：内置国际化支持
- **缓存系统**：支持内存缓存和分布式缓存

## 安装

### 1. 安装 Dart SDK

请先安装 Dart SDK 2.5.0 或更高版本。

### 2. 添加依赖

在 `pubspec.yaml` 文件中添加：

```yaml
dependencies:
  Q:
    path: /path/to/Q.dart
  # 其他依赖...
```

## 快速开始

### 1. 创建应用

```dart
import 'package:Q/Q.dart';

void main() {
  // 创建应用实例
  Application app = Application();
  
  // 初始化应用
  app.init();
  
  // 定义路由
  app.get('/hello', (Context context) async {
    return 'Hello, Q.dart!';
  });
  
  // 启动服务器
  app.listen(8080);
  print('Server started on port 8080');
}
```

### 2. 运行应用

```bash
dart main.dart
```

## 扩展能力

### 1. 配置驱动的 CORS（含预检）

跨域策略完全由 `configure.yml` 的 `application.configuration.request` 决定，不再硬编码 `*`：

```yaml
application:
  configuration:
    request:
      allowedOrigins: ['*']                                   # 或 ['https://a.com', '^https://.*\.b\.com$']
      allowedMethods: GET,POST,PUT,DELETE,OPTIONS
      allowedHeaders: Content-Type,Authorization
      allowedCredentials: ['true']                            # 非空即允许携带凭证
      maxAge: 3600
```

- `allowedOrigins` 为空或含 `*`：放开所有来源，响应 `Access-Control-Allow-Origin: *`
- 含具体来源：按精确匹配或 `^...$` 正则匹配，命中后回显请求方 Origin，并追加 `Vary: Origin`
- 未命中的来源：普通请求不写 CORS 头，`OPTIONS` 预检直接返回 `403`
- `OPTIONS` 预检由 `CorsInterceptor` 短路应答（`204` + `Access-Control-Allow-*`），不会进入路由

### 2. 静态资源服务

```dart
Application app = Application();
app.init();

// URL 前缀 -> 磁盘目录，可选缓存时间（秒）
app.serveStatic('/assets', 'public');
app.serveStatic('/upload', 'D:/data/upload', cacheSeconds: 3600);
```

- 仅响应 `GET`/`HEAD`，目录不提供索引（`/assets/` 本身返回 404）
- 自动带 `ETag`、`Last-Modified`、`Cache-Control`、`Accept-Ranges: bytes`，命中缓存返回 `304`
- 支持单段 `Range` 请求：`bytes=0-499`、`bytes=500-`、`bytes=-200`，返回 `206` + `Content-Range`
- `Range` 越界返回 `416` + `Content-Range: bytes */总长`；`If-Range` 与当前 `ETag` 不符时回落成 `200` 完整内容
- 文件按流式读出，不会整读进内存；`..`、编码穿越、绝对路径等越界访问返回 `403`

### 3. 全局异常处理

框架默认把未捕获异常收敛为 `500` + `{"status":500,"error":"Internal Server Error"}`（不泄漏堆栈），并触发 `ApplicationListenerType.ERROR` 事件。需要自定义时：

```dart
app.onException((HttpRequest req, HttpResponse res, dynamic error, StackTrace stack) async {
  res.statusCode = 502;
  res.headers.contentType = ContentType.json;
  res.write('{"status":502,"error":"Bad Gateway"}');
});
```

传入 `null` 可恢复默认处理器。

框架自身产生的语义错误不会再走 `500`：

| 场景 | 状态码 | 说明 |
|---|---|---|
| 路径不存在 | `404` | 交给 `handlers[404]` |
| 路径存在但方法不支持 | `405` | 带 `Allow: POST` 这样的允许方法列表 |
| 请求体超过上限 | `413` | 带 `Connection: close`，声明了 `Content-Length` 时在入口就拒绝 |
| 并发已满且排队超时 | `503` | 带 `Retry-After: 1`，是可重试信号 |
| 处理超时（`Router.timeout`） | `504` | |
| 未捕获异常 | `500` | 走全局异常处理器 |

连接池容量由 `server.maxConcurrentConnections` 控制，排队时长由 `server.connectionTimeout`（秒）控制，
单请求体上限由 `server.maxRequestBodySize` 控制（默认 `10mb`，可写 `10485760`、`512kb`）：

```yaml
server:
  maxConcurrentConnections: 1000<int>
  connectionTimeout: 30<int>
  maxRequestBodySize: 10mb<string>
```

> 注意：JSON / 表单 / 文本请求体在创建上下文时就被 resolver 读完并放进 `Request.data`，
> 处理器里不要再直接 `req.toList()`（单订阅流会抛 `Stream has already been listened to`），
> 需要请求体请用 `@Body()` 参数或 `context.request.data`。需要放大上传体积时同时调大 `maxRequestBodySize`。

### 4. 中间件与写前处理器

中间件（`Middleware`）分 BEFORE / AFTER 两段，AFTER 执行时响应已经写出 socket，
所以“压缩、加响应头、访问日志”这类必须在 flush 前完成的事，需要用写前处理器：

```dart
// 短路型中间件：超限直接 429，且不进入路由
app.use(RateLimitMiddleware(maxRequests: 100, windowSeconds: 60));

// 写前处理器：按 order 从大到小执行
app.addResponseProcessor(CompressionMiddleware(minSize: 1024)); // gzip/deflate + Vary
app.addResponseProcessor(ResponseTimeMiddleware());             // X-Response-Time
app.addResponseProcessor(RequestLogMiddleware());               // 访问日志
```

自定义中间件推荐继承 `MiddlewareAdapter`，只需实现 `handle`：

```dart
class AuthMiddleware extends MiddlewareAdapter {
  AuthMiddleware() : super(type: MiddlewareType.BEFORE, name: 'auth', priority: 90);

  @override
  Future<Context> handle(Context context, Function onFinished, Function onError) async {
    if (context.request.req.headers.value('Authorization') == null) {
      context.response.status = 401;
      context.response.committed = true; // 告诉框架：响应已定，跳过路由
      return context;
    }
    return await onFinished();
  }
}
```

`Response` 现在暴露 `body` / `headers` / `statusCode` / `committed`，
写前处理器可以直接读写；`committed = true` 会让服务器跳过路由匹配与后续处理器。

### 5. CSRF 与 XSS

CSRF 采用无状态双提交 Cookie：令牌 = `base64Url({token, issuedAt, expiry})` 写进 Cookie，
前端把同一枚令牌放进请求头；服务端只比对随机串，不保存任何状态，多实例部署天然可用。

```yaml
security:
  csrf:
    enabled: true
    protectedMethods: POST,PUT,DELETE,PATCH
    tokenMaxAge: 3600000        # 毫秒
    tokenHeader: X-CSRF-Token
    tokenCookie: csrf_token
    cookieHttpOnly: false       # 双提交要求 JS 能读到 Cookie；纯服务端渲染可置 true
  xss:
    enabled: true
    blockRequest: true
```

- Cookie 只在缺失或已过期时下发，不会每次响应轮换（否则多标签页、并发请求会互相作废令牌）
- 令牌过期、畸形、头与 Cookie 不一致，统一 `403` + JSON，不会变成 `500`
- `XSS` 拦截 query 与请求头里的可疑脚本并返回 `400`；安全响应头在路由前写入，
  可以正常出现在响应上（放在 `postHandle` 会因响应已提交而全部失效）
- 请求体不在拦截器里检查：此时 body 尚未被 resolver 读取，强行读会消费掉请求流

### 6. 缓存

```dart
CacheManagerImpl cache = CacheManagerImpl(redisClient: client);   // 有客户端走 Redis，否则内存
CacheManagerImpl strict = CacheManagerImpl.requireRedis(configure, client); // 必须 Redis，缺客户端直接报错
```

`RedisCache` 的值经过类型标记包装，`"123"` 这类字符串不会在读回时变成 `int`；
`ttl` 小于 1 秒按 1 秒下发（Redis 的 `setex` 不接受 0），小于等于 0 直接删除。

### 7. 可观测性与优雅停机

```dart
app.enableObservability(
  healthPath: '/health',
  metricsPath: '/metrics',
  exposeMetrics: true,
  checks: {'database': () async => await pingDb()},
);

// 停机：先停止接收新连接，等在途请求结束（默认 5 秒），再释放连接池
await app.close(drainTimeout: Duration(seconds: 10));
```

- `GET /health`：`{"status":"UP","uptimeSeconds":..,"activeRequests":0,"totalRequests":..,"checks":{...}}`，任一探针失败或抛异常即 `DOWN`
- `GET /metrics`：请求总数、在途数、4xx/5xx 计数、状态码分桶、平均/最大延迟、Top 路径
- 路径统计默认最多 200 条（`pathCardinality` 可看 `tracked/limit/overflowed`），超出并入 `__other__`：`/users/123` 这类动态路径不会把内存吃穿
- 停机窗口内的新请求返回 `503` + `Retry-After: 1` + `Connection: close`，让客户端重试到其他实例

### 8. 参数校验

```dart
app.post('/users', (Context context, [HttpRequest req, HttpResponse res]) async {
  Map body = context.request.data ?? {};
  Validator validator = Validator();
  validator.check('name', body['name']).required().minLength(2).maxLength(20);
  validator.check('age', body['age']).required().integer().range(1, 150);
  validator.check('email', body['email']).required().email();
  validator.throwIfInvalid();          // 失败 -> 400 + {"errors":{"name":["不能为空"]}}
  return {'created': true};
});
```

- 可用规则：`required` / `string` / `integer` / `number` / `boolean` / `minLength` / `maxLength` / `range` / `pattern` / `email` / `oneOf`
- 同一字段链上只报第一条错误；`null` 会跳过除 `required` 之外的规则
- 想自己决定状态码时用 `validator.errorsOrNull()`，例如返回 `422`

### 9. WebSocket

```dart
app.webSocket('/ws/echo', (WebSocket socket, HttpRequest request) async {
  await for (dynamic message in socket) {
    socket.add(message);
  }
});
app.webSocket('/ws/*', (WebSocket socket, HttpRequest request) async {   // 前缀匹配
  socket.add('hello ${request.uri.path}');
  await socket.close();
});
```

- 只接管 `Upgrade: websocket` 请求，普通 HTTP 打到同一路径返回 `426` + `Upgrade: websocket`
- 升级成功后的连接不进入拦截器/中间件/路由，生命周期由回调负责
- 回调异常只关闭当前连接，服务器继续服务其它请求

### 10. 路由分组（Blueprint）与分组中间件

```dart
Blueprint api = Blueprint('api', prefix: '/api')
  ..use(AuthMiddleware())      // 只对 /api/* 生效
  ..use(AuditMiddleware());

api.get('/users/:id', (Context context, [HttpRequest req, HttpResponse res]) async {
  return {'id': context.router.pathVariables['id']};
});

app.registerBlueprint(api);
```

- 分组中间件按 `priority` 从大到小包裹，第一个进入、最后退出；`onFinished()` 进入下一层
- 短路时只需设 `context.response.statusCode` 与 `context.response.body` 后返回，框架照常写出（不必自己 `close()`）
- 组外路由不会执行该组中间件；分组中间件不注册到全局中间件列表

### 11. OpenAPI 文档

```dart
app.enableOpenApi(
  path: '/openapi.json',
  info: {'title': 'Q.dart API', 'version': '1.0.0'},
  servers: [{'url': 'https://api.example.com'}],
);
```

- 从已注册路由生成 OpenAPI 3.0.3：`/users/:id` → `/users/{id}`，路径参数带 `required: true`
- 同一路径的多个方法合并进同一个 pathItem；文档在请求时生成，后注册的路由也会出现
- 请求体 schema 无法从闭包推断，需要业务侧自行补充（生成器只保证路径/方法/参数骨架正确）

### 12. HTTPS

```yaml
https:
  enabled: true
  certificatePath: cert/server.pem      # 证书链（PEM）
  privateKeyPath: cert/server.key       # 私钥（PEM，可带密码）
  certificatePassword: ''               # 私钥密码，无密码留空
  clientCertificateRequired: false
  trustedCaCertificatePath: ''          # 要求客户端证书时必填
```

- `enabled: true` 时 `Application.listen()` 走 `HttpServer.bindSecure`，**与 HTTP 同一条请求管线**（拦截器 / 中间件 / 路由 / 静态资源 / WebSocket 全部有效）
- 证书或私钥不可用会**启动失败**（`StateError`，stage 置 `STOPPED`），不会静默退化成明文 HTTP
- 可直接用 `HttpsConfigure.createSecurityContext()` 自己构建 `SecurityContext`
- `tlsVersions` / `cipherSuites` / `enableHttp2` / `enableTls13` 在 dart:io 下无法强制，启动日志会逐条提示「已忽略」，不再假装生效
- `ApplicationHttpsServerDelegate` 现在只是转调 `ApplicationHttpServerDelegate`；旧实现是一套只回固定字符串、绕过全部框架逻辑的假服务

### 13. 请求体 XSS 过滤

```yaml
security:
  xss:
    enabled: true
    blockRequest: true            # true: 命中即 400；false: 就地净化后继续
    protectedContentTypes:        # 只对这些类型生效（比 mimeType，忽略 charset）
      - application/json
      - application/x-www-form-urlencoded
```

- 过滤点在 `resolveRequest` 之后、中间件之前：此时 `Request.data` 已就绪，不会像拦截器阶段那样把 body 流读空
- 命中返回 `400` + `{"field":"profile.bio","reason":"xss_payload_detected"}`，嵌套对象用点号、数组用下标定位
- `blockRequest: false` 时对命中字段做 `XssFilter.sanitize`，业务拿到的是净化后的值
- 事件处理器特征改为**已知事件名白名单**：`one = 1`、`only = true` 这类普通文本不再被误判（旧正则 `on\w+\s*=` 会误杀）

### 14. SQLite

```dart
SqliteConnection db = SqliteConnection(databasePath: ':memory:');  // 或文件路径
await db.execute('CREATE TABLE users (id INTEGER PRIMARY KEY AUTOINCREMENT, name TEXT NOT NULL)');
int id = await db.insert('INSERT INTO users (name) VALUES (?)', params: ['alice']);
int affected = await db.execute('UPDATE users SET name = ? WHERE id = ?', params: ['bob', id]);
List<Map<String, dynamic>> rows = await db.query('SELECT * FROM users');
await db.close();
```

- 默认 `:memory:`；文件路径的父目录不存在会自动创建，需要原生库（Windows `sqlite3.dll`、Linux `libsqlite3`）
- `execute` 返回受影响行数，`insert` 返回自增主键，`query` 返回按列顺序排列的 `Map`
- 事务不支持嵌套：重复 `beginTransaction`、无事务时 `commit`/`rollback` 都抛 `StateError` 而不是静默失败
- 默认开启 `PRAGMA foreign_keys` 与 `busy_timeout`；打开失败抛 `DatabaseException`（带排查指引），SQL 自身错误保留驱动异常
- `SqliteConnection` 已从 `package:Q/Q.dart` 导出（此前被注释掉，包外无法使用）

### 15. 依赖注入与模块化

框架自带一套基于 `dart:mirrors` 的轻量 IoC 容器、事件总线与模块系统，不需要额外依赖。

```dart
@Service()
class UserService {
  final UserRepository repository;

  @ConfigValue('app.user.prefix:user-')
  String prefix;

  UserService(this.repository);      // 构造器注入

  @PostConstruct()
  void init() { /* 依赖都就绪后执行 */ }

  @PreDestroy()
  void dispose() { /* 容器关闭时逆序执行 */ }
}

@Service('userRepository')
class UserRepositoryImpl implements UserRepository { /* ... */ }
```

```dart
Application application = await ApplicationBootstrap.run(args);

// 组件扫描：把库里带 @Component/@Service/@Repository/@Controller 的类注册进容器
application.scanComponents(<LibraryMirror>[reflectLibrary().first]);

// 也可以手动注册 / 取用
application.registerBean(UserService(application.getBean(UserRepository)), name: 'userService');
UserService userService = application.getBean(UserService);

// 事件总线：同步分发、异常隔离
application.eventBus.subscribe(ApplicationReadyEvent, (ApplicationEvent event) {
  print('ready at ${event.timestamp}');
});
application.onReady(() => print('初始化完成'));

// 模块：依赖拓扑排序 + 条件装配 + 逆序停止
application.registerModule(ModuleDefinition(
  name: 'user',
  requires: <String>['database'],
  components: <Type>[UserService, UserRepositoryImpl],
  condition: () => application.getProperty('feature.user') != null,
));
application.moduleRegistry.startAll();
```

容器行为约定：

- **同名多候选**按 `@Primary` → 精确类型 → 名称 决策，仍不唯一抛 `NoUniqueBeanException`，不会随便挑一个
- **循环依赖**抛 `CircularDependencyException` 并带完整链路，不做「提前暴露半成品」兜底
- **单例注册即创建**（错误在启动期暴露）；**原型注册不预热**，每次 `getBean` 新建
- **构造器注入**取带 `@Autowired` 的构造器，否则唯一的公开构造器；字段注入支持 `@Autowired` / `@Qualifier` / `@ConfigValue`
- `@ConfigValue('key:default')` 支持点号路径下钻与冒号默认值，转换失败抛 `TypeConversionException` 而不是塞错误类型
- `Application.close()` 的顺序：广播关闭事件 → 停模块（逆序）→ 停服务器并等在途请求 → 销毁 Bean（逆序 `@PreDestroy`）→ 关事件总线

### 16. 验证

仓库带十四份不依赖 `package:test` 的集成校验脚本（真实起服务 + `HttpClient` 断言）：

```bash
dart test/extension_verify.dart      # CORS / 静态资源 Range / 405 / 异常 / 压缩 / 耗时头
dart test/middleware_verify.dart     # 限流 429 与短路语义
dart test/overload_verify.dart       # 并发打满连接池 -> 503 + Retry-After
dart test/body_limit_verify.dart     # 请求体超限 -> 413（含 chunked）
dart test/security_verify.dart       # CSRF 双提交 / 令牌过期 / 安全头 / XSS 拦截
dart test/observability_verify.dart  # /health /metrics 与优雅停机
dart test/validation_verify.dart     # 参数校验 400 + 字段明细
dart test/websocket_verify.dart      # 升级回环 / 前缀端点 / 426 / 异常隔离
dart test/openapi_verify.dart        # OpenAPI 路径参数与文档结构
dart test/blueprint_middleware_verify.dart  # 分组中间件短路与顺序
dart test/sqlite_verify.dart         # 内存库/文件库 CRUD、事务、外键、错误转换
dart test/https_verify.dart          # TLS 真实生效、明文被拒、坏证书启动失败
dart test/xss_body_verify.dart       # 请求体 XSS 400、嵌套路径、误判回归
dart test/container_verify.dart      # 容器装配 / 扫描 / 事件 / 模块启停 / 循环依赖
```

单元测试遵循 Dart 约定命名为 `*_test.dart`，直接 `dart test` 即可；连接池行为（超时异常、交接计数、空闲复用）见 `test/connection_pool_test.dart`，
CSRF 生成器与 Redis 序列化见 `test/security_test.dart`，指标聚合与健康探针见 `test/observability_test.dart`，
校验规则见 `test/validator_test.dart`，WebSocket 路径匹配见 `test/websocket_test.dart`，OpenAPI 转换规则见 `test/openapi_test.dart`，
分组中间件见 `test/blueprint_test.dart`，SQLite 与 HTTPS 配置见 `test/sqlite_test.dart` / `test/https_test.dart`，
请求体 XSS 见 `test/xss_body_test.dart`，配置列表解析见 `test/configure_util_test.dart`，
容器与组件扫描见 `test/container_test.dart` / `test/component_scanner_test.dart`，
事件总线见 `test/event_bus_test.dart`，模块系统见 `test/module_registry_test.dart`，
配置类型转换见 `test/type_converter_test.dart`。

## 文档

详细的技术文档和使用指南已迁移到 [GitHub Pages](https://yourusername.github.io/Q.dart)。

### 文档内容

- **快速开始**：框架的基本使用方法
- **路由系统**：路由配置、参数处理、路由组等
- **中间件**：自定义中间件的创建和使用
- **安全功能**：CSRF 保护、XSS 防护、认证授权等
- **数据库集成**：连接池、ORM、数据库迁移等
- **配置管理**：配置文件和环境变量的使用
- **国际化**：多语言支持的配置和使用
- **缓存系统**：内存缓存和分布式缓存的使用
- **部署指南**：应用的构建和部署方法
- **API 参考**：框架的 API 文档

### 本地文档

您也可以在本地构建文档：

```bash
# 安装文档构建工具
npm install -g docsify-cli

# 进入文档目录
cd docs

# 启动本地文档服务器
docsify serve
```

然后访问 `http://localhost:3000` 查看文档。

## 示例项目

查看 `example` 目录中的示例项目，了解框架的使用方法。

## 贡献

欢迎贡献代码、报告问题或提出建议！

## 许可证

MIT License
