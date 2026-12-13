## 1.1.9

- 修复依赖安全公告（dev 依赖，仅测试使用）
  - `dio` 3.0.10 → 5.4.3+1：修复 HTTP method 字符串的 CRLF 注入（GHSA-9324-jv53-9cc8 / GHSA-jwpw-q68h-r678，high）
  - `http` 0.12.2 → 0.13.5：修复请求头注入（GHSA-4rgh-jx4f-qfcq，moderate）
- 移除 `cookie_jar`：`test/router_test.dart` 里只有 import、没有任何使用，且 1.x 绑定 dio 3
- 说明：库本身仍兼容 SDK 2.2；`dio`/`http` 的修复版本要求 Dart 2.15，因此跑测试的工具链需要 2.15+（当前 `D:\dart-sdk` 为 2.15.1）
- 验证：全量单测 301 项通过，`dart analyze lib test` 0 error / 0 warning
## 1.1.8

- 新增架构层：`lib/src/container`（IoC/DI 容器）、`lib/src/event`（事件总线）、`lib/src/module`（模块系统），约 2000 行
- `DefaultBeanContainer`：注册即创建单例、原型不预热、类型/名称/名称+类型三种取法、父子容器、`@Primary` → 精确类型 → 唯一 的候选决策、`@PostConstruct` / `@PreDestroy` 逆序生命周期
- 循环依赖抛 `CircularDependencyException` 并带链路；候选不唯一抛 `NoUniqueBeanException`；缺 Bean 抛 `NoSuchBeanException`
- 新增组件扫描 `ComponentScanner`：`@Component` / `@Service` / `@Repository` / `@Controller` / `@BeanComponentScope` / `@Primary` / `@Order`，只实现一个接口时自动把接口作为对外类型
- 新增 `ReflectiveBeanFactory`：构造器注入（`@Autowired` 优先）+ 字段注入（`@Autowired` / `@Qualifier`）+ `@ConfigValue` 配置注入，支持参数名提示兜底
- 新增 `TypeConverter`：String/int/double/num/bool/Duration/List/Set/Map/enum，`500ms`/`5s`/`2m`/`1h`/`1d` 时长解析，转换失败给出可选值与定位信息
- 新增 `EventBus`：同步分发（发布后断言副作用不竞态）、监听器异常隔离并聚合为 `EventDispatchException`、`subscribeOnce`、句柄取消订阅
- 新增 `ModuleRegistry`：依赖拓扑排序、环检测、条件装配、启动失败回滚已启动模块、逆序停止
- `Application` 接线：`beanContainer` / `eventBus` / `moduleRegistry` / `setProperty` / `getBean` / `registerBean` / `publishEvent` / `registerModule` / `scanComponents` / `onReady`
- `Application.close()` 顺序固定为：关闭事件 → 停模块 → 停服务器 → 销毁 Bean → 关事件总线
- 修复 `MapPropertyResolver` 不支持 `a.b.c` 点号路径（嵌套配置读不到，只能读扁平键）
- 修复 `registerDefinition` 对原型作用域也预热实例，导致构造器副作用多执行一次
- 新增 `test/container_test.dart`（25 项）、`component_scanner_test.dart`（10 项）、`event_bus_test.dart`（11 项）、`module_registry_test.dart`（15 项）、`type_converter_test.dart`（16 项）与 `test/container_verify.dart`
## 1.1.7

- 修复 `https.enabled: true` 完全不生效：`Application.listen()` 以前无条件 `HttpServer.bind()`，配了证书也在跑明文
- HTTPS 与 HTTP 合并到同一条请求管线（原来 `ApplicationHttpsServerDelegate` 是独立假实现，只回 `HTTPS Server Running`，绕过拦截器/中间件/路由/静态资源）
- 证书或私钥不可用时启动失败并置 `stage = STOPPED`，不再静默降级；新增 `HttpsConfigure.createSecurityContext()`
- `HttpsConfigure` 补默认值（未 init 时 `!enabled` 会在 null 上抛 `NoSuchMethodError`）；`tlsVersions`/`cipherSuites`/`enableHttp2`/`enableTls13` 无法在 dart:io 生效，改为启动时明确提示「已忽略」
- 修复 `SqliteConnection` 查询必崩：驱动 1.x 的 `Row` 没有 `columnCount`/`columnName(i)`，改用 `row.keys`
- 修复 `SqliteConnection.execute` 拿不到受影响行数（`db.updatedRows` 不存在，应为 `getUpdatedRows()`），`insert` 返回 `lastInsertRowId`
- `SqliteConnection` 增加：文件库父目录自动创建，默认开启 `foreign_keys` 与 `busy_timeout`，事务嵌套/空事务抛 `StateError`，打开失败抛新增的 `DatabaseException`
- `SqliteConnection` 恢复从 `package:Q/Q.dart` 导出（此前被注释，包外无法使用）
- 新增请求体 XSS 过滤 `XssBodySanitizer`：在 `resolveRequest` 之后、中间件之前检查 `Request.data`，命中返回 `400` + 命中字段路径（`blockRequest: false` 时就地净化）
- `security.xss.protectedContentTypes` 现在真的按 content-type 生效（此前只存在配置里）
- `XssFilter` 事件处理器正则由 `on\w+\s*=` 改为已知事件名白名单，`one = 1` / `only = true` 不再被误判为攻击
- 修复 `ConfigureUtil.convertToListString`：flow 风格 `[a, b]` 被 YAML 解析器拆成 `"[a"`/`"b]"`、嵌套列表未摊平时返回坏值，导致所有列表型配置「写了不生效」
- 修复 `MetricsCollector` 路径统计无上限的内存泄漏：`/users/123` 这类动态路径每个 id 都会新增 key，现默认上限 200，超出并入 `__other__` 桶，`snapshot()` 暴露 `pathCardinality`
- 新增 `test/sqlite_test.dart`（15 项）、`test/https_test.dart`（10 项）、`test/xss_body_test.dart`（13 项）、`test/configure_util_test.dart`（8 项）与 `test/sqlite_verify.dart`、`test/https_verify.dart`、`test/xss_body_verify.dart`
- 新增 `test/example/https_resources`（自签证书）、`https_broken_resources`、`xss_resources`

## 1.1.6

- 新增路由分组中间件：`Blueprint.use()` / `useAll()`，只在该组路由命中后执行（原来 `Middleware.group` 字段没有任何运行时语义）
- 中间件按 `priority` 从大到小包裹，第一个进入、最后退出；可通过 `onFinished()` 进入下一层
- 中间件短路不再需要自己 close 响应：设 `statusCode` + `body` 后直接返回，框架照常写出（状态码与内容类型保留）
- `handleRouter` 增加 `committed` 早退：分组中间件或处理器已自行写出响应时，不再用处理结果覆盖
- 修复 `timeout_test` 的时序断言过紧（200ms 延迟 vs `duration < 200ms`），改 800ms 延迟 + 500ms 阈值，消除并行跑测时的偶发失败
- 新增 `test/blueprint_test.dart`（8 项）、`test/blueprint_middleware_verify.dart`（12 项）与 `test/example/blueprint_resources`

## 1.1.5

- 新增 OpenAPI 3.0 文档生成：`Application.enableOpenApi()` 注册 `GET /openapi.json`
- 路由 `/users/:id` 自动转成 `/users/{id}`，路径参数落到 `parameters`（`in: path`、`required: true`）
- 同一路径的多个方法合并进同一个 pathItem；`operationId` 取路由名，缺省按方法与路径生成
- 支持自定义 `info`、`servers`；文档在请求时生成，后注册的路由也会出现在文档里
- 新增 `test/openapi_test.dart`（6 项）、`test/openapi_verify.dart`（18 项）与 `test/example/openapi_resources`

## 1.1.4

- 新增 WebSocket 支持：`Application.webSocket(path, handler)`，支持 `/ws` 精确匹配与 `/ws/*` 前缀匹配
- 升级请求在拦截器/中间件/路由之前直接接管，不进入请求体读取与响应处理器
- 普通 HTTP 请求打到 WebSocket 路径返回 `426` + `Upgrade: websocket`，不再 404/500
- 回调异常只关闭当前连接并打印，不影响服务器其它请求；未注册路径的普通请求仍是 404
- 新增 `test/websocket_test.dart`（6 项）、`test/websocket_verify.dart`（11 项）与 `test/example/websocket_resources`

## 1.1.3

- 新增参数校验：`Validator` 链式规则 + `ValidationException`，框架统一映射 `400` + `errors` 字段明细（不再落 500）
- 内置规则：`required` / `string` / `integer` / `number` / `boolean` / `minLength` / `maxLength` / `range` / `pattern` / `email` / `oneOf`
- 同一字段链上只记录第一条错误，避免「不能为空」+「长度不足」这类重叠提示
- `null` 跳过非 `required` 规则；数字字符串按整数/数字接受，适配表单与 query 场景
- `Validator.errorsOrNull()` 支持业务自定义响应（例如 422）
- 新增 `test/validator_test.dart`（14 项）、`test/validation_verify.dart`（14 项）与 `test/example/validation_resources`

## 1.1.2

- 新增可观测性：`Application.enableObservability()` 注册 `GET /health` 与 `GET /metrics`（路径可改、指标可关闭）
- `/health` 输出 `status`/`uptimeSeconds`/`activeRequests`/`totalRequests`，支持 `checks` 自定义探针，探针抛异常判 `DOWN` 而不是把健康检查打挂
- `/metrics` 输出请求总数、在途数、4xx/5xx 计数、状态码分桶、平均/最大延迟与 Top 路径
- 新增 `MetricsCollector`（进程内聚合，不保存原始样本）并在请求入口埋点
- 优雅停机：`Application.close({drainTimeout})` 先停止接收新连接，再等待在途请求结束（默认 5 秒），最后释放连接池；原实现先关连接池，在途请求可能拿到已关闭的池
- 停机中到达的请求返回 `503` + `Retry-After: 1` + `Connection: close`，不再被静默挂住（原来 `stage != RUNNING` 时直接返回，响应没人关）
- 新增 `test/observability_test.dart`（7 项）、`test/observability_verify.dart`（16 项）与 `test/example/observability_resources`

## 1.1.1

- 修复 CSRF 令牌过期返回 `500`：`CsrfTokenGenerator.validateAndExtractToken` 改为返回 `null`（原实现抛 `Exception('Token expired')`，被统一异常处理兜成 500），畸形/空令牌同样返回 `null`
- 修复 `security.csrf.tokenMaxAge` 完全不生效：令牌载荷写入 `issuedAt`，按毫秒比对 `issuedAt + tokenMaxAge`；内嵌 `expiry` 已过同样判过期（取更严的一方）
- 修复 CSRF Cookie 永远下发不出去：改在 `preHandle` 写入（`postHandle` 阶段响应已提交，`res.cookies.add` 抛 `HTTP headers are not mutable`）
- CSRF Cookie 不再每次响应轮换，只在缺失或已过期时下发，避免多标签页/并发请求互相作废令牌
- CSRF Cookie 的 `httpOnly` 改为配置项 `security.csrf.cookieHttpOnly`（默认 `false`，双提交方案需要 JS 读取），并按 `tokenMaxAge` 写 `Max-Age`
- `security.csrf.tokenHeader` / `tokenCookie` 真正接线（此前拦截器忽略配置，用硬编码名）
- CSRF 令牌比对改为恒定时间；`403` 统一返回 JSON 体
- 修复 XSS 安全响应头全部失效：安全头从 `postHandle` 移到 `preHandle` 写入，不再触发 `HttpException: HTTP headers are not mutable`
- 修复 XSS 拦截器在 `headers.forEach` 里 `close()` 后只 `return` 的问题，现正确中断后续处理并返回 `400` JSON
- 修复 `RedisCache` 字符串往返类型漂移：`"123"` 这类「长得像 JSON」的字符串会被 `jsonDecode` 变成 `int`/`Map` 再 `as V` 抛 `CastError`，改为带类型标记的 JSON 封装
- 修复 `RedisCache` 的 `ttl < 1s` 会发 `setex 0`（redis 直接报错），现向上取整到 1 秒；`ttl <= 0` 按删除处理
- 新增 `CacheManagerImpl.requireRedis`：要求 Redis 时缺客户端在启动期报错，不再静默降级到内存缓存；补 `isRedisBacked`
- 新增 `test/security_test.dart`（11 项）与 `test/security_verify.dart`（28 项端到端断言）、`test/example/security_resources` 配置

## 1.1.0

- 新增请求体上限：`server.maxRequestBodySize`（默认 `10mb`，支持 `10485760` / `512kb` 写法），入口按 `Content-Length` 快速拒绝，流式读取按累计字节兜住 chunked，统一返回 `413` + `Connection: close`
- 新增 `PayloadTooLargeException`；`RequestUtil.getRequestBodyBytes/String` 支持 `maxBytes`，超限时继续把剩余字节读掉再抛，避免半读连接被复用导致客户端「响应头之前连接被关闭」
- `MultipartFormDataResolver` 改走 `RequestUtil`，multipart 也受统一上限约束
- 修复 `HttpPrefetchInterceptor` 与 `CorsInterceptor` 重复应答：裸 `OPTIONS` 统一由 `CorsConfigure` 出图、状态码统一 `204`
- 修复 `resolver_test` 的 `MockHttpRequest` 未实现 `listen`，流式读取请求体会抛 `NoSuchMethodError`（补齐单订阅流语义）
- 静态资源支持 `Range`：单段 `bytes=a-b` / `a-` / `-n`，返回 `206` + `Content-Range`，越界 `416`，`If-Range` 不符时回落 `200`；统一输出 `Accept-Ranges: bytes`
- 新增 `StaticResourceHelper.resolveRange` / `ifRangeMatches` 与 `RangeResult`
- 修复连接池超时被当成 `500`：新增 `ConnectionPoolTimeoutException`，服务器映射为 `503` + `Retry-After`
- 修复连接池释放时把连接直接交接给等待者却仍递减占用计数的问题（`inUseConnections` 会越用越小，最终突破并发上限）
- 修复连接池用「排队超时」判断连接寿命，导致空闲连接被周期性误判失效
- 修复连接池等待超时的定时器未取消，留下悬挂 `Timer`
- 修复 `close()` 在从未 `listen` 时访问空连接池
- 路由未命中时区分 `404` 与 `405`：同路径存在其它方法则返回 `405` + `Allow`，并补 `RouterHelper.allowedMethods`
- `handleRouter` 的 `SocketException` / `TimeoutException` 统一改走 JSON 错误响应（`503` / `504`），不再只改状态码
- 新增 `test/connection_pool_test.dart`、`test/overload_verify.dart` 与 `test/example/overload_resources` 配置
- 配置驱动的 CORS：`allowedOrigins`/`allowedHeaders`/`allowedMethods`/`allowedCredentials`/`maxAge` 真正生效，支持 `*` 通配与正则来源匹配
- 新增 `CorsInterceptor` 预检应答（`204` + `Access-Control-Allow-*`），来源不被允许时返回 `403`
- 新增静态资源服务：`Application.serveStatic(urlPrefix, dir, {cacheSeconds})`，支持 `ETag`/`Last-Modified`/`304`/`HEAD`、MIME 识别与目录越界拦截
- 新增全局异常处理：`Application.onException(callback)`，默认输出 `500` + JSON 兜底，并触发 `ERROR` 事件
- 修复未匹配路由返回 `500` 的问题，现正确走 `404` 处理器
- 移除 `OKHandler`/`ResponseHelper` 中硬编码的 `Access-Control-Allow-*` 响应头
- 新增 `Response.body` / `headers` / `statusCode` / `committed`，补齐响应对象抽象
- 新增写前响应管线 `ResponseProcessor` 与 `Application.addResponseProcessor`，在结果转换后、写出前执行
- 复活四个中间件：`CompressionMiddleware`（gzip/deflate + `Vary: Accept-Encoding`）、`ResponseTimeMiddleware`（`X-Response-Time`）、`RequestLogMiddleware`（访问日志）、`RateLimitMiddleware`（`429` + `Retry-After` + 短路跳过路由）
- 新增 `MiddlewareAdapter` 基类，自定义中间件只需实现 `handle`
- 修复中间件回调签名不匹配导致 `onFinished()` 抛 `NoSuchMethodError` 的问题
- 接线 HTTPS：`Configuration.httpsConfigure` 补上并纳入初始化，`ApplicationHttpsServerDelegate` 补 `dart:convert`
- 恢复 `sqlite3 ^1.0.0` 依赖，`SqliteConnection` 重新可编译
- 修复未 listen 时 `close()` 抛 `NoSuchMethodError`
- 修复 `addListener`/`use` 在 `init()` 之前或重复 `init()` 之后注册项丢失的问题（监听器与中间件现在不会被重置清空）
- 修复 `FileUtil.getFileName` 只按 `/` 切分导致 Windows 下配置文件/资源查找失败（`application.yml` 一直加载不到）
- 测试文件恢复 Dart 约定命名 `*_test.dart`，`dart test` 重新可发现；手动演示脚本改为 `*_manual.dart` 不再被测试发现
- 新增 `http` 开发依赖，修复 `timeout_test` 无法编译
- 修复示例工程中的 `LoggerMiddleware`、`@Locale`、`Request` 注解与 `Request.method/path` 编译错误

## 1.0.0

- Initial version, created by Stagehand

