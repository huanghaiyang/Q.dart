import 'dart:io';

import 'package:Q/src/helpers/StaticResourceHelper.dart';
import 'package:Q/src/resource/StaticResource.dart';

/// 静态资源处理器。
///
/// 在路由匹配之前执行，命中映射前缀且文件存在时直接完成响应：
/// + 支持 `GET` / `HEAD`；
/// + 输出 `Content-Type`、`ETag`、`Last-Modified`、`Cache-Control`；
/// + 命中 `If-None-Match` / `If-Modified-Since` 时返回 `304`；
/// + 阻止 `..` 目录穿越，返回 `403`。
class StaticResourceHandler {
  static const String ETAG = 'ETag';

  static const String LAST_MODIFIED = 'Last-Modified';

  static const String CACHE_CONTROL = 'Cache-Control';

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

    DateTime lastModified = file.lastModifiedSync();
    String etag = StaticResourceHelper.etagOf(file);

    res.headers.set(ETAG, etag);
    res.headers.set(LAST_MODIFIED, HttpDate.format(lastModified));

    if (StaticResourceHelper.isNotModified(req.headers, etag, lastModified)) {
      res.statusCode = HttpStatus.notModified;
      return true;
    }

    res.headers.set(CACHE_CONTROL, resource.cacheSeconds > 0 ? 'public, max-age=${resource.cacheSeconds}' : 'no-cache');
    res.headers.contentType = StaticResourceHelper.contentTypeOf(file.path);
    res.headers.contentLength = file.lengthSync();

    if (req.method.toUpperCase() == 'HEAD') {
      return true;
    }
    await res.addStream(file.openRead());
    return true;
  }
}