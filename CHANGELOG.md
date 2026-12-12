## 1.1.0

- 新增配置驱动的 CORS：`allowedOrigins`/`allowedHeaders`/`allowedMethods`/`allowedCredentials`/`maxAge` 真正生效，支持 `*` 通配与正则来源匹配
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