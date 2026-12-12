import 'dart:io';

import 'package:Q/src/exception/IllegalArgumentException.dart';
import 'package:Q/src/helpers/StaticResourceHelper.dart';

/// 一条静态资源映射：把 URL 前缀映射到本地目录。
///
/// ```dart
/// app.serveStatic('/assets', './public');
/// // GET /assets/css/app.css -> <cwd>/public/css/app.css
/// ```
class StaticResource {
  /// 规范化后的 URL 前缀，例如 `/assets`。
  final String pattern;

  /// 本地目录（构造时转换为绝对路径）。
  final String directory;

  /// 浏览器缓存秒数，`0` 表示 `no-cache`。
  final int cacheSeconds;

  factory StaticResource(dynamic pattern, dynamic directory, {dynamic cacheSeconds}) {
    String normalizedPattern = StaticResourceHelper.normalizePattern(pattern);
    if (normalizedPattern.isEmpty) {
      throw IllegalArgumentException(message: 'The pattern of static resource should not be empty.');
    }
    String dir = directory == null ? '' : directory.toString().trim();
    if (dir.isEmpty) {
      throw IllegalArgumentException(message: 'The directory of static resource:$normalizedPattern should not be empty.');
    }
    return StaticResource._(normalizedPattern, Directory(dir).absolute.path, _toCacheSeconds(cacheSeconds));
  }

  StaticResource._(this.pattern, this.directory, this.cacheSeconds);

  /// 请求路径是否落在当前映射前缀下。
  bool matches(dynamic requestPath) {
    String path = requestPath == null ? '' : requestPath.toString();
    if (path.isEmpty) return false;
    if (pattern == '/') return path.startsWith('/');
    return path == pattern || path.startsWith('$pattern/');
  }

  /// 去掉前缀后的相对路径，未命中时返回空串。
  String relativePath(dynamic requestPath) {
    String path = requestPath == null ? '' : requestPath.toString();
    if (!matches(path)) return '';
    if (pattern == '/') return path;
    String relative = path.substring(pattern.length);
    while (relative.startsWith('/')) {
      relative = relative.substring(1);
    }
    return relative;
  }

  /// 解析出本地文件；路径非法（穿越目录、目录索引）时返回 `null`。
  File resolve(dynamic requestPath) {
    String relative = StaticResourceHelper.sanitize(relativePath(requestPath));
    if (relative.isEmpty) return null;
    String full = '$directory${Platform.pathSeparator}${relative.replaceAll('/', Platform.pathSeparator)}';
    File file = File(full);
    String normalized = file.absolute.path;
    if (normalized != directory && !normalized.startsWith('$directory${Platform.pathSeparator}')) {
      return null;
    }
    return file;
  }

  static int _toCacheSeconds(dynamic value) {
    if (value == null) return 0;
    if (value is int) return value < 0 ? 0 : value;
    int parsed = int.tryParse(value.toString().trim());
    if (parsed == null || parsed < 0) return 0;
    return parsed;
  }
}