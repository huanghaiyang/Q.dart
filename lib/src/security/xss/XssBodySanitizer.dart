import 'dart:io';

import 'package:Q/src/exception/XssDetectedException.dart';
import 'package:Q/src/security/xss/XssFilter.dart';

/// 请求体 XSS 过滤。
///
/// 为什么单独做一层：`XssInterceptor.preHandle` 不能碰请求体——那时 body
/// 还没被 resolver 读取，抢读会把流消费掉，后面的 JSON/表单解析直接空。
/// 请求体只有在 `resolveRequest` 之后才是可用的 `Request.data`，
/// 所以过滤点放在「解析完成、进入中间件之前」，由服务器调用本类。
///
/// 语义：
/// * `blockRequest = true`（默认）：命中即抛 [XssDetectedException]，请求被 400 拒绝；
/// * `blockRequest = false`：就地清洗（`XssFilter.sanitize`），业务拿到的是净化后的值；
/// * content-type 不在 `protectedContentTypes` 内时完全跳过（例如上传二进制）。
class XssBodySanitizer {
  /// 递归深度上限，防御异常构造的深层嵌套
  static const int _maxDepth = 20;

  /// 对 [data] 做就地检查/清洗，返回处理后的 Map。
  ///
  /// [protectedContentTypes] 为空表示不限制类型。
  static Map sanitize(Map data, {
    bool blockRequest = true,
    List<String> protectedContentTypes,
    ContentType contentType,
  }) {
    if (data == null || data.isEmpty) {
      return data;
    }
    if (!_isProtected(contentType, protectedContentTypes)) {
      return data;
    }
    return _walkMap(data, blockRequest, '', 0);
  }

  /// 判断某个 content-type 是否需要过滤。
  ///
  /// 只比较 mimeType（`application/json; charset=utf-8` 与 `application/json` 等价）。
  static bool _isProtected(ContentType contentType, List<String> protectedContentTypes) {
    if (protectedContentTypes == null || protectedContentTypes.isEmpty) {
      return true;
    }
    if (contentType == null || contentType.mimeType == null) {
      return false;
    }
    String mimeType = contentType.mimeType.toLowerCase();
    for (String item in protectedContentTypes) {
      if (item == null) continue;
      String expected = item.split(';').first.trim().toLowerCase();
      if (expected.isEmpty) continue;
      if (expected == mimeType) {
        return true;
      }
    }
    return false;
  }

  static Map _walkMap(Map data, bool blockRequest, String prefix, int depth) {
    Map result = Map();
    data.forEach((key, value) {
      String path = prefix.isEmpty ? '$key' : '$prefix.$key';
      result[key] = _walkValue(value, blockRequest, path, depth + 1);
    });
    return result;
  }

  static dynamic _walkValue(dynamic value, bool blockRequest, String path, int depth) {
    if (value is String) {
      return _handleString(value, blockRequest, path);
    }
    if (depth > _maxDepth) {
      return value;
    }
    if (value is Map) {
      return _walkMap(value, blockRequest, path, depth);
    }
    if (value is List) {
      List result = List();
      for (int i = 0; i < value.length; i++) {
        result.add(_walkValue(value[i], blockRequest, '$path[$i]', depth + 1));
      }
      return result;
    }
    return value;
  }

  static String _handleString(String value, bool blockRequest, String path) {
    if (value.isEmpty || !XssFilter.containsXss(value)) {
      return value;
    }
    if (blockRequest) {
      throw XssDetectedException(
        field: path,
        value: value.length > 120 ? '${value.substring(0, 120)}...' : value,
      );
    }
    return XssFilter.sanitize(value);
  }
}