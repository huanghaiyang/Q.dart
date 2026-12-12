import 'dart:io';

/// 静态资源的路径、类型与缓存校验工具。
///
/// 这里的逻辑都是纯函数（除 [etagOf] 需要读取文件元信息），
/// 便于单独测试，也便于被 `StaticResource` 与 `StaticResourceHandler` 复用。
class StaticResourceHelper {
  /// 常见静态资源扩展名到 MIME 的映射。
  static const Map<String, String> MIME_TYPES = const <String, String>{
    'html': 'text/html; charset=utf-8',
    'htm': 'text/html; charset=utf-8',
    'css': 'text/css; charset=utf-8',
    'js': 'application/javascript; charset=utf-8',
    'mjs': 'application/javascript; charset=utf-8',
    'json': 'application/json; charset=utf-8',
    'map': 'application/json; charset=utf-8',
    'xml': 'application/xml; charset=utf-8',
    'txt': 'text/plain; charset=utf-8',
    'md': 'text/markdown; charset=utf-8',
    'csv': 'text/csv; charset=utf-8',
    'svg': 'image/svg+xml',
    'png': 'image/png',
    'jpg': 'image/jpeg',
    'jpeg': 'image/jpeg',
    'gif': 'image/gif',
    'webp': 'image/webp',
    'ico': 'image/x-icon',
    'bmp': 'image/bmp',
    'woff': 'font/woff',
    'woff2': 'font/woff2',
    'ttf': 'font/ttf',
    'otf': 'font/otf',
    'eot': 'application/vnd.ms-fontobject',
    'wasm': 'application/wasm',
    'mp3': 'audio/mpeg',
    'mp4': 'video/mp4',
    'webm': 'video/webm',
    'pdf': 'application/pdf',
    'zip': 'application/zip'
  };

  /// 规范化映射前缀：以 `/` 开头、去掉尾部 `/`，`/assets/**` 等同于 `/assets`。
  static String normalizePattern(dynamic pattern) {
    String value = pattern == null ? '' : pattern.toString().trim();
    if (value.isEmpty) return '';
    value = value.replaceAll('\\', '/');
    if (!value.startsWith('/')) {
      value = '/$value';
    }
    while (value.length > 1 && value.endsWith('/')) {
      value = value.substring(0, value.length - 1);
    }
    if (value.endsWith('/**')) {
      value = value.substring(0, value.length - 3);
    }
    if (value.isEmpty) {
      value = '/';
    }
    return value;
  }

  /// 把请求路径转换为安全的相对路径。
  ///
  /// 返回空串表示路径不合法（包含编码穿越、反斜杠、空字符或 `..` 段），
  /// 也可以用于表示「目录本身」（静态资源不提供目录索引）。
  static String sanitize(dynamic requestPath) {
    String path = requestPath == null ? '' : requestPath.toString();
    if (path.isEmpty) return '';
    try {
      path = Uri.decodeComponent(path);
    } catch (e) {
      return '';
    }
    if (path.indexOf('\u0000') >= 0 || path.indexOf('\\') >= 0) {
      return '';
    }
    List<String> segments = List<String>();
    for (String segment in path.split('/')) {
      if (segment.isEmpty || segment == '.') continue;
      if (segment == '..') return '';
      segments.add(segment);
    }
    return segments.join('/');
  }

  /// 根据文件扩展名推断 `Content-Type`，未知类型回落为二进制流。
  static ContentType contentTypeOf(dynamic path) {
    String value = path == null ? '' : path.toString();
    int index = value.lastIndexOf('.');
    if (index == -1 || index == value.length - 1) {
      return ContentType.binary;
    }
    String extension = value.substring(index + 1).toLowerCase();
    String mime = MIME_TYPES[extension];
    if (mime == null) {
      return ContentType.binary;
    }
    try {
      return ContentType.parse(mime);
    } catch (e) {
      return ContentType.binary;
    }
  }

  /// 生成弱 ETag：长度 + 最后修改时间戳。
  static String etagOf(File file) {
    int length = file.lengthSync();
    int modified = file.lastModifiedSync().millisecondsSinceEpoch;
    return '"$length-$modified"';
  }

  /// 判断客户端的 `Range` 是否仍然有效（`If-Range`）。
  ///
  /// `If-Range` 的值要么是 ETag，要么是 HTTP 日期：只有与当前资源一致时才响应
  /// 分段，否则必须回落到完整内容，避免把新旧两个版本拼在一起。
  static bool ifRangeMatches(HttpHeaders headers, String etag, DateTime lastModified) {
    if (headers == null) return true;
    String ifRange = headers.value('if-range');
    if (ifRange == null) return true;
    String value = ifRange.trim();
    if (value.isEmpty) return true;
    if (value.startsWith('"') || value.startsWith('W/')) {
      return value == etag;
    }
    if (lastModified == null) return false;
    try {
      DateTime since = HttpDate.parse(value);
      return lastModified.millisecondsSinceEpoch ~/ 1000 <= since.millisecondsSinceEpoch ~/ 1000;
    } catch (e) {
      return false;
    }
  }

  /// 解析 `Range` 请求头。
  ///
  /// 只支持 `bytes` 单位的单段请求：多段请求按「取第一段」处理，
  /// 这也是 RFC 7233 允许的服务端简化方式。
  static RangeResult resolveRange(dynamic headerValue, int totalLength) {
    if (headerValue == null) return RangeResult.none();
    String value = headerValue.toString().trim();
    if (value.isEmpty) return RangeResult.none();
    int equalIndex = value.indexOf('=');
    if (equalIndex <= 0 || value.substring(0, equalIndex).trim().toLowerCase() != 'bytes') {
      // 不认识的单位（或格式错误）：按 RFC 忽略 Range，返回完整内容
      return RangeResult.none();
    }
    if (totalLength < 0) return RangeResult.none();

    String spec = value.substring(equalIndex + 1).split(',')[0].trim();
    if (spec.isEmpty) return RangeResult.none();
    int dashIndex = spec.indexOf('-');
    if (dashIndex == -1) return RangeResult.none();

    String startText = spec.substring(0, dashIndex).trim();
    String endText = spec.substring(dashIndex + 1).trim();
    int start;
    int end;
    if (startText.isEmpty) {
      // 后缀区间：bytes=-200 表示最后 200 字节
      int suffix = int.tryParse(endText);
      if (suffix == null) return RangeResult.none();
      if (suffix <= 0) return RangeResult.unsatisfiable();
      start = totalLength - suffix;
      if (start < 0) start = 0;
      end = totalLength - 1;
    } else {
      int parsedStart = int.tryParse(startText);
      if (parsedStart == null || parsedStart < 0) return RangeResult.none();
      start = parsedStart;
      if (endText.isEmpty) {
        end = totalLength - 1;
      } else {
        int parsedEnd = int.tryParse(endText);
        if (parsedEnd == null || parsedEnd < parsedStart) return RangeResult.none();
        end = parsedEnd > totalLength - 1 ? totalLength - 1 : parsedEnd;
      }
    }
    if (totalLength == 0 || start >= totalLength || end < start) {
      return RangeResult.unsatisfiable();
    }
    return RangeResult.satisfiable(start, end);
  }

  /// 判断客户端缓存是否仍然有效（`If-None-Match` 或 `If-Modified-Since`）。
  static bool isNotModified(HttpHeaders headers, String etag, DateTime lastModified) {
    if (headers == null) return false;

    String ifNoneMatch = headers.value('if-none-match');
    if (ifNoneMatch != null && ifNoneMatch.trim() == etag) {
      return true;
    }

    String ifModifiedSince = headers.value('if-modified-since');
    if (ifModifiedSince != null && lastModified != null) {
      try {
        DateTime since = HttpDate.parse(ifModifiedSince);
        // HTTP 日期只有秒级精度，比较时按秒截断，避免同秒内被误判为已更新
        return lastModified.millisecondsSinceEpoch ~/ 1000 <= since.millisecondsSinceEpoch ~/ 1000;
      } catch (e) {
        return false;
      }
    }
    return false;
  }
}

/// `Range` 解析结果。
///
/// 三种情况要区分清楚：
/// + `requested == false`：没有 `Range`（或单位不认识），按完整内容响应 `200`；
/// + `satisfiable == true`：响应 `206` + `Content-Range`；
/// + `requested && !satisfiable`：越界，必须响应 `416` + `Content-Range: bytes */总长`。
class RangeResult {
  final bool requested;
  final bool satisfiable;
  final int start;
  final int end;

  const RangeResult._(this.requested, this.satisfiable, this.start, this.end);

  factory RangeResult.none() => const RangeResult._(false, false, 0, -1);

  factory RangeResult.unsatisfiable() => const RangeResult._(true, false, 0, -1);

  factory RangeResult.satisfiable(int start, int end) => RangeResult._(true, true, start, end);

  /// 分段长度（字节数）。
  int get length => end - start + 1;

  /// `Content-Range` 的取值，例如 `bytes 0-499/1234`。
  String contentRange(int totalLength) => 'bytes $start-$end/$totalLength';

  /// `416` 场景下的 `Content-Range`，例如 `bytes */1234`。
  static String unsatisfiedRange(int totalLength) => 'bytes */$totalLength';
}