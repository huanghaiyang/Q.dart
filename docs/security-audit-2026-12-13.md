# Q.dart 安全审计报告

- 审计对象：`D:\work\Q.dart`（HEAD `e14be42`）
- 审计范围：`lib/` 全量 351 个文件、约 20148 行；重点覆盖 `security/`、`cache/`、`multipart/`、`database/`、`graphql/`、`cors/`、`websocket/`、`delegate/`、`observability/`、`openapi/`、`i18n/`、`helpers/`
- 方法：源码逐点阅读 + 高危 API 全库检索 + 可复现探针脚本（探针已删除，输出见各条目「验证」）
- 结论：**确证 22 项问题，其中 6 项高危、11 项中危、5 项低危**。没有发现命令注入、动态代码执行、关闭 TLS 校验、硬编码生产密钥等更严重的问题；但 GraphQL/Repository 的 SQL 拼接、CORS 默认放开、WebSocket 绕过认证链路属于可直接利用的设计级缺陷。

## 一、问题总览

> 修复状态：SEC-01～SEC-14、SEC-17～SEC-20、SEC-22 已落地代码并有回归用例；
> SEC-15 已提供 `useSSL` 开关（默认关闭以兼容既有部署，生产需显式开启）；
> SEC-16 已消除边界扫描的 O(n²) 与逐字节裁剪；SEC-21 仅清理了会泄露请求数据的日志点，
> 其余启动/异常日志保留，待引入统一 Logger 后再统一收口。

| ID | 严重度 | 类别 | 位置 | 状态 |
| --- | --- | --- | --- | --- |
| SEC-01 | 高 | SQL 注入 | `lib/src/graphql/adapter/GraphQLDatabaseAdapter.dart` | 已修复 |
| SEC-02 | 高 | SQL 注入（sink 暴露） | `lib/src/database/Repository.dart` | 已修复 |
| SEC-03 | 高 | CORS 配置缺陷 | `lib/src/cors/CorsConfigure.dart` | 已修复 |
| SEC-04 | 高 | 认证绕过 / CSWSH | `ApplicationHttpServerDelegate.dart`、`WebSocketRegistry.dart` | 已修复 |
| SEC-05 | 高 | 缓存机密性缺失 | `CacheSecurityUtils.dart`、`SecureCacheWrapper.dart` | 已修复（格式 v2，兼容读旧数据） |
| SEC-06 | 高 | 敏感信息写入日志 | `MultipartTransformer.dart`、`MultipartValueMap.dart` | 已修复 |
| SEC-07 | 中高 | JWT 验签逻辑错误 | `lib/src/security/auth/JwtAuthentication.dart` | 已修复 |
| SEC-08 | 中高 | 口令哈希强度不足 | `lib/src/security/SecurityUtils.dart` | 已修复（PBKDF2-HMAC-SHA256） |
| SEC-09 | 中高 | 授权判定可绕过 | `lib/src/security/auth/AuthInterceptor.dart` | 已修复 |
| SEC-10 | 中 | CSRF 令牌方案弱 | `lib/src/security/csrf/CsrfInterceptor.dart` | 已修复（同源校验 + SameSite） |
| SEC-11 | 中 | 限流可绕过 + 内存增长 | `RateLimitMiddleware.dart`、`RateLimiter.dart` | 已修复 |
| SEC-12 | 中 | GraphQL 复杂度防护失效 | `lib/src/graphql/GraphQLHandler.dart` | 已修复 |
| SEC-13 | 中 | 缓存键碰撞 | `lib/src/cache/CacheSecurityUtils.dart` | 已修复 |
| SEC-14 | 中 | Token 生命周期缺陷 | `JwtAuthentication.dart` | 已修复（jti 吊销 + 刷新轮换） |
| SEC-15 | 中 | 数据库链路未加密 | `MySQLConnection.dart`、`PostgreSQLConnection.dart` | 已补 `useSSL`，默认需显式开启 |
| SEC-16 | 中 | Multipart 解析健壮性 | `MultipartTransformer.dart` | 已修复（线性扫描 + 下标裁剪） |
| SEC-17 | 中 | XSS 黑名单可绕过 | `XssFilter.dart`、`XssInterceptor.dart` | 已修复（实体/控制字符归一 + jsonEncode） |
| SEC-18 | 中 | 迁移事务失效 | `lib/src/database/MigrationRunner.dart` | 已修复（`_ScopedConnectionPool`） |
| SEC-19 | 低中 | 运维端点默认无鉴权 | `ObservabilityHandler.dart`、`Application.enableOpenApi` | 已加 `accessToken` 可选鉴权 |
| SEC-20 | 低中 | 响应先写后抛异常 | `UnSupportedContentTypeInterceptor.dart` | 已修复（415 + return false） |
| SEC-21 | 低 | 调试日志泛滥 | 全库 `print(` | 部分修复：敏感日志已清，余项待 Logger |
| SEC-22 | 低 | 请求体字符解码错误 | `lib/src/utils/RequestUtil.dart` | 已修复（UTF-8 + allowMalformed） |

## 二、详细条目

### SEC-01 GraphQL 数据库适配器把客户端参数直接拼进 SQL（高危）

**位置**：`lib/src/graphql/adapter/GraphQLDatabaseAdapter.dart:39-56`、`:77-81`

```dart
case 'findWhere':
  return await repository.findWhere(
    where: args['where'],          // 来自 GraphQL 请求参数
    params: args['params'],
    orderBy: args['orderBy'],      // 同样来自请求参数
    ...
case 'deleteWhere':
  return await repository.deleteWhere(where: args['where'], params: args['params']);
```

`args` 是 GraphQL 解析出来的、完全由请求方控制的值，最终进入 `BaseRepository` 的字符串拼 SQL（见 SEC-02）。`where` 传入 `1=1 OR 1=1`、`1=1; DROP TABLE ...`（驱动允许多语句时）、`orderBy` 传 `(SELECT ...)` 均可直接生效；`deleteWhere` 还能一次删表。

**影响**：一旦业务按框架提供的适配层写法暴露 `findWhere/deleteWhere` 字段，就是**远程 SQL 注入 + 任意数据删除**，且绕过 ORM 参数绑定。

**修复**：

1. 适配层禁止接受 `where/orderBy` 原始字符串，只接受「字段名 + 操作符 + 值」的结构化条件，由框架生成 SQL 并把值放进 `params`；
2. `orderBy` 必须与实体字段白名单比对，`limit/offset` 强制 `int` 且设上限；
3. `deleteWhere` 在适配层直接移除，或要求显式 `allowBulkDelete` 开关 + 审计日志。

### SEC-02 Repository 基础类对外暴露原始 SQL 片段（高危）

**位置**：`lib/src/database/Repository.dart:148-160`、`:245-255`、`:263-273`

```dart
String sql = 'SELECT * FROM $_tableName';
if (where != null && where.isNotEmpty) {
  sql += ' WHERE $where';          // 原样拼接
}
if (orderBy != null && orderBy.isNotEmpty) {
  sql += ' ORDER BY $orderBy';     // 原样拼接
}
if (limit != null) sql += ' LIMIT $limit';
```

值参数用了 `?` 绑定，但 `where/orderBy/limit/offset/_tableName/_primaryKey` 全是插值。作为「框架基类」，它没有任何机制阻止调用方把 request 数据传进来，也没有文档级警告。

**影响**：业务侧最常见的写法 `findWhere(where: 'name = \'${req.name}\'')` 直接注入；表名/主键名来自动态配置时同样可注入。

**修复**：提供 `whereEquals(Map<String, dynamic>)`、`whereIn`、`orderByField(String, {bool desc})` 等结构化 API，把 `where/orderBy` 收成私有；保留裸 SQL 的入口改名为 `unsafeRawQuery` 并加 `@Deprecated` 级警告。

### SEC-03 CORS 默认为 `*`，开启凭证后回显任意 Origin（高危）

**位置**：`lib/src/cors/CorsConfigure.dart:95, 127-136, 148-151`；`HttpRequestConfigure` 的 `allowedOrigins` 默认为空列表

```dart
bool get allowAllOrigins => allowedOrigins.isEmpty || allowedOrigins.contains('*');

String resolveOrigin(dynamic requestOrigin) {
  ...
  if (allowAllOrigins) {
    return allowCredentials ? origin : '*';   // 凭证开启时回显任意来源
  }
  ...
  if (allowCredentials) headers[ALLOW_CREDENTIALS] = 'true';
}
```

**验证**（`CorsConfigure` 实测输出）：

```
=== 凭证开启但未配置来源 ===
allowAllOrigins=true
Access-Control-Allow-Origin: https://evil.example
Vary: Origin
Access-Control-Allow-Credentials: true

=== 未配置任何项（默认） ===
Access-Control-Allow-Origin: *
```

**影响**：

- 默认（未配置）= 任意站点可跨域读取所有未带凭证的接口响应；
- 只配 `allowedCredentials: true` 而忘配 `allowedOrigins`（很容易发生）= **任意站点带 Cookie 跨域读写**，等价于把 CSRF 防护和同源策略一起关掉；
- 与 SEC-10（CSRF 令牌不绑定会话）叠加后可完整接管账户。

**修复**：`allowedOrigins` 为空时应视为「不允许任何跨域」而不是「允许全部」；`allowCredentials == true` 且未显式配置来源时启动期直接抛错；回显 Origin 前必须命中白名单。

### SEC-04 WebSocket 升级绕过全部拦截器与中间件，且不校验 Origin（高危）

**位置**：`lib/src/delegate/ApplicationHttpServerDelegate.dart:195-200`；`lib/src/websocket/WebSocketRegistry.dart:37-38, 69-101`

```dart
// WebSocket 升级：命中端点就直接接管，不进入拦截器/中间件/路由。
if (await WebSocketRegistry.instance.handle(req)) {
  return true;
}
```

`WebSocketRegistry.handle` 内部直接 `WebSocketTransformer.upgrade(request)`，既不调用认证，也不检查 `Origin`/`Sec-WebSocket-Protocol`。

**影响**：

1. 即使启用了 `AuthInterceptor`，任何注册过的 `/ws/*` 端点**完全不需要登录**即可连接并收发业务消息；
2. 没有 Origin 校验 → 跨站 WebSocket 劫持（CSWSH）：受害者浏览器带着 Cookie 连上攻击者页面发起的 WS，攻击者可读取推送数据、代发指令；
3. 与 SEC-14 的 `auth_token` Cookie 提取方式叠加时危害放大。

**修复**：升级前先跑一遍 `httpRequestInterceptorChain.applyPreHandle`（至少 Auth/CSRF），或在 `app.webSocket()` 注册时强制要求 `authenticate` 回调；增加 Origin 白名单校验；对消息做大小/频率限制。

### SEC-05 缓存「加密」只是 base64，机密性为零（高危）

**位置**：`lib/src/cache/CacheSecurityUtils.dart:48-53`；`lib/src/cache/SecureCacheWrapper.dart:18, 60-63`

```dart
static String encrypt(String data, String key) {
  final salt = generateSalt();
  final combined = '$salt:$data';
  final hash = md5.convert(utf8.encode(combined + key)).toString();
  return base64Encode(utf8.encode('$salt:$hash:$data'));   // 明文直接进 base64
}
```

**验证**：

```
cipher=eFRZQXRtc1k5UTVYampibzpjODVhMDdmMTZlNWQwMWViMWI4NjFkNjk3OTBiMWJmMzpjYXJkPTYyMjIwMjAyMDAxMTIyMzM0NDU=
plaintext visible after base64 decode: true
decrypt without key? null
```

`key` 只参与 md5 完整性标签，不参与任何加密；`decrypt` 用不匹配的 key 也能读出数据（只是 hash 校验失败返回 null，而 hash 用公开的 md5 结构，去掉校验即可还原）。另外：

- `SecureCacheWrapper.set` 只在 `CacheSecurityUtils.isSensitiveData(value)` 为真时「加密」，判定是 5 条正则（信用卡/CVV/邮箱/日期/手机号），**对象、Map、其他敏感字段一律明文落缓存**；
- 默认密钥 `'default_encryption_key'`（`SecureCacheWrapper.dart:18`、`CacheManagerImpl.dart:25`）；
- 盐用 `Random()`（`CacheSecurityUtils.dart:41`），非 `Random.secure`；
- 完整性用 md5，可构造碰撞。

**影响**：任何能读 Redis（快照、备份、`MONITOR`、越权访问、内网横向）的人 `base64 -d` 即得全部「加密」数据；「加密开关默认开启」会给使用者虚假的安全感。

**修复**：用 AES-GCM（或 ChaCha20-Poly1305）做真正的加解密，key 从 KMS/环境变量注入并强制非默认值；删除 `isSensitiveData` 启发式，改为调用方显式标记敏感字段；盐用 `Random.secure()`。

### SEC-06 Multipart 解析把表单值、文件内容打印到标准输出（高危）

**位置**：`lib/src/multipart/MultipartTransformer.dart:163-164, 176-177, 253-259, 297, 367, 440, 445`；`MultipartValueMap.dart:202-207`

```dart
print('Extracted part bytes first 50: ${partBytes.take(50).toList()}');
print('Info: $info');                                  // Content-Disposition 原文
print('Added value: ${value.name} = ${value is CommonValue ? value.value : 'MultipartFile'}');
print('Result map: $result');                          // 整个表单
```

`MultipartValueMap.operator []` 每次取值还会打印整个 `store`（含文件字节数组）：

```dart
V operator [](Object key) {
  print('Store: $store');
  print('Trying to get key: $key');
  ...
```

**影响**：登录表单的明文密码、上传文件前 50 字节、完整表单内容全部进入 stdout/容器日志，属于**凭据与个人信息泄露**；同时每次取值打印全部字节会造成严重性能问题（大文件时日志体积爆炸）。

**修复**：删除全部调试 `print`，改用可关闭的 logger 且默认不记录值；`operator []` 去掉打印。

### SEC-07 JWT 验签把整条 token 当数据重算，校验恒为 false（中高）

**位置**：`lib/src/security/auth/JwtAuthentication.dart:84-87`、`:241-245`

```dart
// 生成
String signature = _createSignature('$encodedHeader.$encodedPayload');

// 校验
String signature = _createSignature(token);            // 传入了整条 token
String expectedSignature = token.split('.')[2];
return signature == expectedSignature;
```

`_createSignature` 是 `base64Url(hmacSha256(key, data).toString())`（把 digest 的 hex 字符串再 base64，本身也不是标准 JWT 签名格式）。

**验证**（用 `UserCredentials` 建用户 → `authenticate` → `validateToken`）：

```
login ok: true
validate own token: false
rfc-style sig matches token sig: true
```

**影响**：`validateToken` 恒为 false → `AuthInterceptor` 全部 401、`refreshToken` 不可用。当前是 fail-closed（不可直接绕过），但这是「认证整体不可用」的可用性事故；更危险的是修复时若只把校验改成「不比对签名」或「比对 payload」，会瞬间变成**任意伪造 token 通过**。

**修复**：改为对 `header.payload` 计算 HMAC-SHA256 并做 base64url（无 padding），与第三段恒定时间比较；同时校验 `header.alg == HS256`、`typ == JWT`；补充 RFC 7519 测试向量。

### SEC-08 口令哈希名不副实，比较非恒定时间（中高）

**位置**：`lib/src/security/SecurityUtils.dart:37-52, 59-74`；`JwtAuthentication.dart:255-260`

```dart
/// 使用 PBKDF2 算法哈希密码
static String hashPassword(...) {
  var digest = sha256.convert(utf8.encode(password + salt));
  for (int i = 1; i < iterations; i++) {
    digest = sha256.convert(utf8.encode(digest.toString() + salt));  // hex 字符串再哈希
  }
  return '$salt:${digest.toString()}';
}
return expectedHash == actualHashValue;    // 非常量时间
```

**影响**：

- 注释宣称 PBKDF2，实现却是自造的「SHA-256 迭代」，没有 HMAC、没有 XOR，单次成本约为 PBKDF2 的 1/2，GPU/ASIC 破解成本显著低于宣称强度；
- 迭代次数、算法、盐长度没有编码进结果，未来无法平滑升级；
- 比较用 `==`，存在时序侧信道（同文件已有 `secureCompare` 却未使用）；
- `JwtAuthentication._verifyPassword` 更弱：**无盐** `sha256(password)` 且 `==` 比较（`:255-260`）。

**修复**：引入 `package:cryptography` 的 Argon2id/PBKDF2（HMAC-SHA256，≥ 210000 次）或 bcrypt；结果格式 `$argon2id$v=19$m=...,t=...,p=...$salt$hash`；校验统一走 `secureCompare`。

### SEC-09 授权判定存在多处可绕过面（中高）

**位置**：`lib/src/security/auth/AuthInterceptor.dart:24-40, 52-54, 79, 116-128`

1. `authentication == null` 时 `return true`（`:52-54`）——忘记注入认证即全站放行，且无启动期告警；
2. 角色检查只在 `pathRoles.containsKey(path)` 时执行（`:79`）——`/api/admin` 配了角色，但 `/api/admin/users` 未配就**不做任何角色校验**；路径参数化路由（`/api/admin/:id`）也不会命中；
3. `publicPaths` 的 `*` 按前缀匹配（`:118-121`）——配 `/api/public*` 会同时放行 `/api/publicAdmin`、`/api/public-secret`；
4. 单例 `instance()`（`:33-40`）忽略后续所有参数——第二次用不同配置初始化不生效，容易出现「测试环境弱配置带到生产」。

**修复**：`authentication == null` 时启动期抛错或至少 WARN；角色规则改为「前缀 + 最长匹配」并对未覆盖路径默认拒绝（fail-closed）；`publicPaths` 改为精确/`/**` 两段式语义；去掉单例，或在重复初始化时抛错。

### SEC-10 CSRF 双提交方案不绑定会话、不校验 Origin（中）

**位置**：`lib/src/security/csrf/CsrfInterceptor.dart:30, 44, 113-122`

- 令牌 = 随机串 + 时间戳（`CsrfTokenGenerator`），**没有 HMAC 签名、没有与会话/用户绑定**；
- Cookie 只设 `path=/`，未设 `SameSite`，`httpOnly` 默认 `false`（`:30`）；
- 不校验 `Origin`/`Referer`。

**影响**：经典双提交弱点——攻击者若能通过子域写 Cookie（或 XSS），可自行设置 `csrf_token` 并让请求头一致而通过校验；`SameSite` 缺失让跨站请求默认带 Cookie。

**修复**：令牌改为 `HMAC(sessionId, random|timestamp)` 服务端可验证；Cookie 加 `SameSite=Lax/Strict`；对非 GET 请求校验 `Origin` 与 `Host` 一致。

### SEC-11 限流可被请求头绕过，且计数表无界增长（中）

**位置**：`lib/src/middleware/RateLimitMiddleware.dart:30, 100`；`lib/src/cache/RateLimiter.dart:6, 17-25`

```dart
case RateLimitStrategy.HEADER:
  return req.headers.value('X-Client-Id') ?? remoteAddress;   // 客户端完全可控
```

- `HEADER` 策略下攻击者每次换 `X-Client-Id` 即可无限请求；
- `_rateLimits` / `_requests` 两个 Map 只在「有请求进来时」清理过期项，且 key 由客户端控制 → 攻击者用海量不同 `X-Client-Id`（或 `Authorization` 值）撑爆内存，清理逻辑本身还要全表遍历（O(n) 每次请求）→ CPU + 内存双重 DoS。

**修复**：`HEADER` 策略必须配合可信代理白名单（仅内网网关注入时才信任该头）；计数表改为 LRU + 容量上限，或换用固定分片桶；清理改为后台定时。

### SEC-12 GraphQL 防护可被绕过（中）

**位置**：`lib/src/graphql/GraphQLHandler.dart:137-147, 205-229, 384-400`

1. 深度统计是「数花括号」，且**不区分字符串字面量**：

```dart
for (int i = 0; i < query.length; i++) {
  if (query[i] == '{') depth++;
  else if (query[i] == '}') depth--;     // 字符串里的 } 也会减
}
```

攻击者在参数里塞 `"} } } }"` 就能把计数器压到 0 以下，之后无论嵌套多深 `maxDepth` 都不超过 10 → 深度限制失效，深层递归可打爆调用栈。

2. 没有复杂度/别名数量限制：`{ a:user{...} b:user{...} ... }` 单层 1000 个别名 = 1000 次数据库查询（100KB 查询串上限内可塞很多）。
3. 没有内省开关，`__schema` 默认可查，暴露完整数据模型。
4. 异常直接把 `e.toString()` 写回客户端（`:137-147`），泄露 SQL/驱动/内部类名。

**修复**：用真正的 GraphQL AST 解析器计算深度与复杂度；按字段成本设预算（如 1000）；增加别名上限；生产环境关闭内省；错误只返回 `INTERNAL_ERROR` + 请求 id，详情进日志。

### SEC-13 缓存键归一化有损，造成键碰撞（中）

**位置**：`lib/src/cache/CacheSecurityUtils.dart:8-13`

```dart
final sanitized = key.replaceAll(RegExp(r'[<>"/\\]'), '_');
return sanitized.substring(0, sanitized.length > 100 ? 100 : sanitized.length);
```

**验证**：

```
sanitizeKey("user/1")=user_1
sanitizeKey("user_1")=user_1
long keys collide: true
```

**影响**：`user/1` 与 `user_1` 共用一个缓存槽；超长 key 截断后互撞 → 跨用户读到他人缓存（越权）、缓存投毒；`get/set/remove/contains` 都走同一映射，碰撞是双向的。

**修复**：不要用有损替换，改用 `base64url(sha256(key))` 或 `urlEncode` 后取全量哈希作为物理 key，逻辑 key 单独存 meta。

### SEC-14 Token 来源过宽、无法吊销、刷新不过期（中）

**位置**：`JwtAuthentication.dart:94-113, 116-128, 131-135`

- `extractToken` 接受 `?token=`（会进 Nginx/网关访问日志、Referer）与 `auth_token` Cookie（Bearer 体系被降级成 Cookie 认证，配合 SEC-04/SEC-10 可被跨站利用）；
- `revokeToken` 只 `print('Token revoked: $token')`——**未实现吊销，还把完整 token 写进日志**；
- `refreshToken` 不检查吊销列表，过期前可无限续期。

**修复**：只从 `Authorization: Bearer` 取值（Cookie 场景单独做 CSRF 绑定）；实现 jti 黑名单（Redis + TTL）；`refreshToken` 轮换 jti 并校验旧 jti 未被吊销；日志中禁止输出 token。

### SEC-15 数据库连接未启用 TLS（中）

**位置**：`lib/src/database/MySQLConnection.dart:105-115`；`PostgreSQLConnection.dart:89-101`

`MySqlConnection.connect(ConnectionSettings(...))` 没有设置 SSL 相关参数；`PostgreSQLConnection(...)` 也未传 `useSSL`/`sslmode`。默认明文传输，凭据与查询结果可被同网段嗅探。

**修复**：暴露 `sslMode/verifyServerCertificate` 配置并默认 `require`；启动期打印实际 TLS 状态。

### SEC-16 Multipart 解析健壮性不足（中）

**位置**：`MultipartTransformer.dart:122, 144, 309, 378-399`

- 每次找 boundary 都 `List.from(body.getRange(currentPosition, body.length))`，整体近似 O(n²) 且反复全量复制；
- 请求体先整体读进 `List<int>`（`MultipartResolver` 走 `getRequestBodyBytes`），再整体复制多份；`multipart.maxUploadSize` 是**解析完之后**才检查（`MultipartFormDataResolver`），流式上限只靠全局 `maxRequestBodySize` 兜底；
- `ContentType.parse(contentTypeStr)` 未捕获异常（`:399`），畸形 `Content-Type` 直接 500，可用于错误探测/日志刷屏。

**修复**：换流式 multipart 解析（边读边写临时文件）；`maxUploadSize` 在读取阶段就中断；`ContentType.parse` 包 try/catch 回落到 `application/octet-stream`。

### SEC-17 XSS 黑名单可绕过，且误伤正常文本（中）

**位置**：`XssFilter.dart:106-131`；`XssInterceptor.dart:79-88, 129-134`

**验证**：

```
containsXss=true   <script>alert(1)</script>
containsXss=true   <img src=x onerror=alert(1)>
containsXss=false  <a href="javas&#99;ript:alert(1)">x</a>
containsXss=false  <a href="java\tscript:alert(1)">x</a>
containsXss=false  <svg><animate onbegin=alert(1) attributeName=x dur=1s>
containsXss=true   eval(1)
```

HTML 实体编码、制表符分隔的伪协议、未收录的事件名（`onbegin`）均可绕过；反过来 `eval(` 这种正常代码片段会被 400 拒绝（默认 `blockRequest=true`，影响所有 JSON/表单请求）。

另外 `XssInterceptor._reject` 用字符串拼 JSON 且把 query key 直接插入（`"message":"...$key"`），key 含 `"` 时 JSON 结构被破坏。

**修复**：不要做输入侧黑名单。输出侧按上下文转义（HTML/属性/JS/URL），请求侧只保留「明显攻击特征」告警而非阻断；如需过滤，使用白名单 HTML sanitizer（如 `package:html` + 允许标签/属性表）。`_reject` 用 `jsonEncode` 构造。

### SEC-18 迁移事务没有真正生效（中）

**位置**：`MigrationRunner.dart:131-142`

```dart
await _connectionPool.transaction((connection) async {
  await migration.up(_connectionPool);   // 用的是 pool，不是传入的 connection
});
```

事务闭包拿到 `connection` 却没用，迁移语句仍走连接池里的其它连接 → **不在同一事务内**，中途失败会留下半迁移状态；并发启动还会重复执行。另外 `_tableExists` 硬编码 `sqlite_master`（`:110-113`），MySQL/PostgreSQL 下直接抛错。

**修复**：`Migration.up(connection)` 改为接收并使用事务连接；迁移表存在性检查按数据库类型分支；加分布式锁避免多实例并发迁移。

### SEC-19 运维端点默认无鉴权（低中）

`ObservabilityHandler.register` 直接 `application.get('/metrics')`、`'/health'`，`OpenApiGenerator` 的 `/openapi.json` 同理。启用后任何未认证访问者都能拿到请求量、错误率、Top 路径（含业务路径名）和完整路由表，便于踩点。

**修复**：默认只监听内网/本地回环；或在注册时强制要求传入鉴权中间件；文档端点生产默认关闭。

### SEC-20 错误响应先写正文再抛异常（低中）

`UnSupportedContentTypeInterceptor.preHandle` 先 `res.write(...)` 再 `throw`。dart:io 在首次 write 时就提交了 200 响应头，后续异常处理器无法再把状态码改成 415/500，客户端拿到「200 + 错误文案」，同时响应体可能被追加第二段内容。反射写入的 `mimeType` 也未转义。

**修复**：设置状态码与内容类型后再写、写完整即 `close()` 并 `return false`；不要用异常做控制流。

### SEC-21 调试日志泛滥（低）

`lib/` 内 144 处 `print(`，除 SEC-06 外还包括：`ResourceHelper.dart:29` 打印资源目录完整文件列表、`JwtAuthentication.dart:134` 打印 token、`ApplicationHttpServerDelegate` 打印异常与堆栈、`GraphQLSubscriptionHandler` 打印连接信息。日志注入（UA/路径含换行）与生产环境信息泄露面都偏大。

**修复**：统一 logger（级别 + 结构化字段 + 敏感字段脱敏），移除所有 `print`。

### SEC-22 请求体字符串按 Latin-1 解码（低）

`RequestUtil.getRequestBodyString` 用 `String.fromCharCodes(bytes)`，把 UTF-8 字节按单字节码点解释：中文等非 ASCII 内容全部乱码，JSON 解析得到的字段值损坏；基于字符的过滤（长度、关键字）也会被绕过或误判。

**修复**：`utf8.decode(bytes, allowMalformed: true)`。

## 三、已核查、确认不在本轮报告范围内（避免重复怀疑）

| 项 | 结论 |
| --- | --- |
| 静态资源目录穿越 | `StaticResource.sanitize` 拒绝 `..`/反斜杠/NUL 并做 URL 解码，`resolve` 还做了绝对路径前缀校验（`StaticResource.dart:57-67`），**已防护** |
| 命令注入 | 全库无 `Process.run/start` |
| 动态代码执行 | 全库无 `eval`/`Function(` |
| TLS 校验关闭 | 无 `badCertificateCallback`、无 `verify: false` |
| 自建 HTTP 客户端 | 无 `HttpClient(` |
| XML 外部实体（XXE） | `XmlResolver` 只保存原始文本、不解析 XML |
| 模板注入 | 无模板引擎，`views/` 仅两个固定文案视图 |
| 反射式任意对象构造 | 请求数据不参与 `newInstance`，无 mass assignment 路径 |
| 健康检查路径基数 | `MetricsCollector` 有 200 上限并入 `__other__` 桶 |

## 四、修复优先级建议

1. **本周内**：SEC-01 / SEC-02（SQL 注入）、SEC-03（CORS）、SEC-04（WebSocket 绕过）、SEC-06（日志泄露）——这五项都能被外部直接利用。
2. **两周内**：SEC-05（真加密）、SEC-07（JWT 验签，先补测试再改）、SEC-08（口令哈希）、SEC-09（fail-closed 授权）、SEC-14（吊销）。
3. **随版本迭代**：SEC-10 至 SEC-22。

## 五、审计限制

- 只做静态审计 + 少量纯函数探针，未做动态渗透（无部署实例、无外部依赖服务）；
- 第三方依赖（`mysql1`、`postgres`、`sqlite3`、`crypto`）只核对了调用方式，未审计其内部实现；
- `test/`、`example/` 未纳入漏洞面统计（示例配置可能被复制到生产，风险已在正文标注）；
- 行号以 HEAD `e14be42` 为准。