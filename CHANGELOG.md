## 1.1.0

- 新增配置驱动的 CORS：`allowedOrigins`/`allowedHeaders`/`allowedMethods`/`allowedCredentials`/`maxAge` 真正生效，支持 `*` 通配与正则来源匹配
- 新增 `CorsInterceptor` 预检应答（`204` + `Access-Control-Allow-*`），来源不被允许时返回 `403`
- 新增静态资源服务：`Application.serveStatic(urlPrefix, dir, {cacheSeconds})`，支持 `ETag`/`Last-Modified`/`304`/`HEAD`、MIME 识别与目录越界拦截
- 新增全局异常处理：`Application.onException(callback)`，默认输出 `500` + JSON 兜底，并触发 `ERROR` 事件
- 修复未匹配路由返回 `500` 的问题，现正确走 `404` 处理器
- 移除 `OKHandler`/`ResponseHelper` 中硬编码的 `Access-Control-Allow-*` 响应头

## 1.0.0

- Initial version, created by Stagehand