import 'package:Q/src/Method.dart';
import 'package:Q/src/configure/HttpRequestConfigure.dart';
import 'package:Q/src/helpers/HttpMethodHelper.dart';

/// 跨域响应头名称，集中定义，避免在各处写死字符串。
class CorsHeaders {
  static const String ORIGIN = 'origin';

  static const String REQUEST_METHOD = 'access-control-request-method';

  static const String REQUEST_HEADERS = 'access-control-request-headers';

  static const String ALLOW_ORIGIN = 'Access-Control-Allow-Origin';

  static const String ALLOW_METHODS = 'Access-Control-Allow-Methods';

  static const String ALLOW_HEADERS = 'Access-Control-Allow-Headers';

  static const String ALLOW_CREDENTIALS = 'Access-Control-Allow-Credentials';

  static const String EXPOSE_HEADERS = 'Access-Control-Expose-Headers';

  static const String MAX_AGE = 'Access-Control-Max-Age';

  static const String VARY = 'Vary';
}

/// 跨域配置。
///
/// 数据来源为 `application.configuration.request` 下的
/// `allowedOrigins` / `allowedHeaders` / `allowedMethods` /
/// `allowedCredentials` / `maxAge`。
///
/// 规则：
/// + `allowedOrigins` 为空或包含 `*` 时视为允许所有来源（保持历史行为）；
/// + `allowedOrigins` 支持精确匹配与通配符，例如 `https://*.example.com`；
/// + 允许携带凭证（`allowedCredentials` 非空）时不允许回写 `*`，改为回显请求来源；
/// + `allowedHeaders` / `allowedMethods` 为空时使用内置默认集合。
class CorsConfigure {
  static const List<String> DEFAULT_ALLOWED_HEADERS = const <String>[
    'Origin',
    'X-Requested-With',
    'Content-Type',
    'Accept',
    'Authorization'
  ];

  static const List<String> DEFAULT_ALLOWED_METHODS = const <String>[
    'GET',
    'POST',
    'PUT',
    'DELETE',
    'PATCH',
    'HEAD',
    'OPTIONS'
  ];

  final List<String> allowedOrigins;

  final List<String> allowedHeaders;

  final List<String> allowedMethods;

  final bool allowCredentials;

  final int maxAge;

  CorsConfigure({dynamic allowedOrigins, dynamic allowedHeaders, dynamic allowedMethods, dynamic allowedCredentials, dynamic maxAge})
      : this.allowedOrigins = _normalize(allowedOrigins),
        this.allowedHeaders = _normalize(allowedHeaders),
        this.allowedMethods = _normalize(allowedMethods).map((String method) => method.toUpperCase()).toList(),
        this.allowCredentials = _toCredentials(allowedCredentials),
        this.maxAge = _toMaxAge(maxAge);

  /// 从应用配置构建跨域配置。
  factory CorsConfigure.from(HttpRequestConfigure configure) {
    List<String> methods = List<String>();
    dynamic configuredMethods = configure.allowedMethods;
    if (configuredMethods is List) {
      for (dynamic method in configuredMethods) {
        if (method is HttpMethod) {
          methods.add(HttpMethodHelper.getMethodName(method));
        }
      }
    }
    return CorsConfigure(
        allowedOrigins: configure.allowedOrigins,
        allowedHeaders: configure.allowedHeaders,
        allowedMethods: methods,
        allowedCredentials: configure.allowedCredentials,
        maxAge: configure.maxAge);
  }

  /// 是否允许所有来源（未配置或显式配置 `*`）。
  ///
  /// 注意：允许所有来源与「允许携带凭证」是互斥的。两者同时成立时
  /// 回显任意 Origin 会让任意站点带着受害者 Cookie 跨域读写接口，
  /// 等价于关闭同源策略，因此 [isOriginAllowed] / [resolveOrigin] 会按拒绝处理。
  bool get allowAllOrigins => allowedOrigins.isEmpty || allowedOrigins.contains('*');

  /// 允许方法与允许头，用于预检响应。
  String get allowedMethodsValue {
    List<String> methods = allowedMethods.isEmpty ? DEFAULT_ALLOWED_METHODS : allowedMethods;
    return methods.join(', ');
  }

  String allowedHeadersValue([dynamic requestedHeaders]) {
    if (allowedHeaders.contains('*')) {
      String requested = _asString(requestedHeaders);
      return requested.isEmpty ? '*' : requested;
    }
    List<String> headers = allowedHeaders.isEmpty ? DEFAULT_ALLOWED_HEADERS : allowedHeaders;
    return headers.join(', ');
  }

  /// 判断请求来源是否被允许。
  bool isOriginAllowed(dynamic origin) {
    String target = _asString(origin);
    if (target.isEmpty) return false;
    // 通配来源 + 凭证：不回显、不放行，避免任意站点携带 Cookie 访问
    if (allowAllOrigins) return !allowCredentials;
    String normalizedTarget = target.toLowerCase();
    for (String pattern in allowedOrigins) {
      if (_matchOrigin(pattern.toLowerCase(), normalizedTarget)) {
        return true;
      }
    }
    return false;
  }

  /// 计算应答中应回写的 `Access-Control-Allow-Origin`，未命中时返回空串。
  String resolveOrigin(dynamic requestOrigin) {
    String origin = _asString(requestOrigin);
    if (origin.isEmpty) {
      return allowAllOrigins && !allowCredentials ? '*' : '';
    }
    if (allowAllOrigins) {
      // 允许所有来源时只能回 `*`，且不允许与凭证组合：
      // `Access-Control-Allow-Origin: <任意来源>` + `Allow-Credentials: true`
      // 会让任意站点读取带登录态的响应，这里直接按「来源不被允许」处理。
      return allowCredentials ? '' : '*';
    }
    return isOriginAllowed(origin) ? origin : '';
  }

  /// 普通请求（非预检）需要携带的跨域响应头。
  Map<String, String> responseHeaders(dynamic requestOrigin) {
    Map<String, String> headers = Map<String, String>();
    String origin = resolveOrigin(requestOrigin);
    if (origin.isEmpty) return headers;

    headers[CorsHeaders.ALLOW_ORIGIN] = origin;
    if (origin != '*') {
      headers[CorsHeaders.VARY] = 'Origin';
    }
    if (allowCredentials) {
      headers[CorsHeaders.ALLOW_CREDENTIALS] = 'true';
    }
    return headers;
  }

  /// 预检请求（OPTIONS + Access-Control-Request-Method）需要携带的跨域响应头。
  Map<String, String> preflightHeaders({dynamic requestOrigin, dynamic requestMethod, dynamic requestHeaders}) {
    Map<String, String> headers = responseHeaders(requestOrigin);
    if (headers.isEmpty) return headers;

    headers[CorsHeaders.ALLOW_METHODS] = this.allowedMethodsValue;
    headers[CorsHeaders.ALLOW_HEADERS] = this.allowedHeadersValue(requestHeaders);
    if (maxAge > 0) {
      headers[CorsHeaders.MAX_AGE] = maxAge.toString();
    }
    return headers;
  }

  /// 判断预检请求声明的方法是否被允许。
  bool isMethodAllowed(dynamic method) {
    String target = _asString(method).toUpperCase();
    if (target.isEmpty) return false;
    List<String> methods = allowedMethods.isEmpty ? DEFAULT_ALLOWED_METHODS : allowedMethods;
    return methods.contains(target);
  }

  static bool _matchOrigin(String pattern, String origin) {
    if (pattern == origin) return true;
    if (pattern.indexOf('*') == -1) return false;
    String regExp = pattern.split('*').map((String part) => RegExp.escape(part)).join('.*');
    return RegExp('^$regExp\$').hasMatch(origin);
  }

  static List<String> _normalize(dynamic values) {
    List<String> result = List<String>();
    if (values is List) {
      for (dynamic value in values) {
        String item = _asString(value).trim();
        if (item.isNotEmpty && !result.contains(item)) {
          result.add(item);
        }
      }
    } else {
      String item = _asString(values).trim();
      if (item.isNotEmpty) {
        for (String part in item.split(',')) {
          String value = part.trim();
          if (value.isNotEmpty && !result.contains(value)) {
            result.add(value);
          }
        }
      }
    }
    return result;
  }

  static bool _toCredentials(dynamic values) {
    List<String> items = _normalize(values);
    if (items.isEmpty) return false;
    return items.first.toLowerCase() != 'false';
  }

  static int _toMaxAge(dynamic value) {
    if (value == null) return 0;
    if (value is int) return value;
    int parsed = int.tryParse(value.toString().trim());
    return parsed == null ? 0 : parsed;
  }

  static String _asString(dynamic value) {
    return value == null ? '' : value.toString();
  }
}