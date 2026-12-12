import 'dart:io';

import 'package:Q/src/helpers/StaticResourceHelper.dart';
import 'package:Q/src/resource/StaticResource.dart';

/// 静态资源处理器。
///
/// 在路由匹配之前执行，命中映射前缀且文件存在时直接完成响应：
/// + 支持 `GET` / `HEAD`；
/// + 输出 `Content-Type`、`ETag`、`Last-Modified`、`Cache-Control`、`Accept-Ranges`；
/// + 命中 `If-None-Match` / `If-Modified-Since` 时返回 `304`；
/// + 支持单段 `Range` 请求，返回 `206` + `Content-Range`，越界返回 `416`；
/// + 文件按流式读出，不会一次性读进内存；
/// + 阻止 `..` 目录穿越，返回 `403`。
class StaticResourceHandler {
  static const String ETAG = 'ETag';

  static const String LAST_MODIFIED = 'Last-Modified';

  static const String CACHE_CONTROL = 'Cache-Control';

  static const String ACCEPT_RANGES = 'Accept-Ranges';

  static const String CONTENT_RANGE = 'Content-Range';

  /// 返回 `true` 表示请求已被静态资源处理（响应已写入），调用方不应继续匹配路由。
  static Future<bool> handle(HttpRequest req, List<StaticResource> resources) async {
    if (req == null || resources == null || resources.isEmpty) return false;
    String method = req.method.toUpperCase();
    if (method != 'GET' && method != 'HEAD') return false;

    String path = req.uri.path;
    for (StaticResource resource in resources) {
      if (!resource.matches(path)) continue;
      return await _serve(req, resource);
    }
    return false;
  }

  static Future<bool> _serve(HttpRequest req, StaticResource resource) async {
    HttpResponse res = req.response;
    File file = resource.resolve(req.uri.path);
    if (file == null) {
      res.statusCode = HttpStatus.forbidden;
      res.headers.contentType = ContentType.text;
      res.write('Static resource is not allowed.');
      return true;
    }

    FileSystemEntityType type = await FileSystemEntity.type(file.path);
    if (type != FileSystemEntityType.file) {
      return false;
    }

    bool isHead = req.method.toUpperCase() == 'HEAD';
    int totalLength = file.lengthSync();
    DateTime lastModified = file.lastModifiedSync();
    String etag = StaticResourceHelper.etagOf(file);

    res.headers.set(ETAG, etag);
    res.headers.set(LAST_MODIFIED, HttpDate.format(lastModified));
    res.headers.set(ACCEPT_RANGES, 'bytes');

    if (StaticResourceHelper.isNotModified(req.headers, etag, lastModified)) {
      res.statusCode = HttpStatus.notModified;
      return true;
    }

    res.headers.set(CACHE_CONTROL, resource.cacheSeconds > 0 ? 'public, max-age=${resource.cacheSeconds}' : 'no-cache');
    res.headers.contentType = StaticResourceHelper.contentTypeOf(file.path);

    // 只有 If-Range 校验通过时才按分段响应，否则回落成完整内容
    RangeResult range = RangeResult.none();
    if (StaticResourceHelper.ifRangeMatches(req.headers, etag, lastModified)) {
      range = StaticResourceHelper.resolveRange(req.headers.value('range'), totalLength);
    }

    if (range.requested && !range.satisfiable) {
      res.statusCode = HttpStatus.requestedRangeNotSatisfiable;
      res.headers.set(CONTENT_RANGE, RangeResult.unsatisfiedRange(totalLength));
      res.headers.contentLength = 0;
      return true;
    }

    if (range.requested && range.satisfiable) {
      res.statusCode = HttpStatus.partialContent;
      res.headers.set(CONTENT_RANGE, range.contentRange(totalLength));
      res.headers.contentLength = range.length;
      if (isHead) {
        return true;
      }
      await res.addStream(file.openRead(range.start, range.end + 1));
      return true;
    }

    res.headers.contentLength = totalLength;
    if (isHead) {
      return true;
    }
    await res.addStream(file.openRead());
    return true;
  }
}