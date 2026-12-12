import 'dart:convert';
import 'dart:io' as io;

import 'package:Q/src/Context.dart';
import 'package:Q/src/ResponseProcessor.dart';

/// 压缩算法
enum CompressionAlgorithm {
  gzip,
  deflate,
}

/// 响应压缩处理器。
///
/// 注意：它实现的是 [ResponseProcessor] 而不是 [Middleware]——
/// 压缩必须发生在响应写出之前，而 AFTER 中间件执行时响应已经 flush 了。
///
/// ```dart
/// app.addResponseProcessor(CompressionMiddleware());
/// ```
class CompressionMiddleware implements ResponseProcessor {
  @override
  String get name => 'compression';

  @override
  int get order => 50;

  /// 压缩级别
  final int level;

  /// 最小压缩大小（字节），低于该值不压缩
  final int minSize;

  /// 支持的压缩算法，按优先级排列
  final List<CompressionAlgorithm> algorithms;

  CompressionMiddleware({
    this.level = 6,
    this.minSize = 1024,
    this.algorithms = const [CompressionAlgorithm.gzip, CompressionAlgorithm.deflate],
  });

  @override
  Future<void> process(Context context) async {
    if (!_shouldCompress(context)) {
      return;
    }
    String acceptEncoding = context.request.req.headers.value('Accept-Encoding') ?? '';
    CompressionAlgorithm algorithm = _selectAlgorithm(acceptEncoding);
    if (algorithm == null) {
      return;
    }
    dynamic body = context.response.body;
    List<int> data = _toBytes(body);
    List<int> compressed = algorithm == CompressionAlgorithm.gzip
        ? io.GZipCodec(level: level).encode(data)
        : io.ZLibCodec(level: level).encode(data);
    if (compressed.length >= data.length) {
      // 压不动就别压，省带宽但不省 CPU
      return;
    }
    context.response.body = compressed;
    context.response.headers.set('Content-Encoding', algorithm == CompressionAlgorithm.gzip ? 'gzip' : 'deflate');
    context.response.headers.set('Content-Length', compressed.length.toString());
    String vary = context.response.headers.value('Vary');
    if (vary == null) {
      context.response.headers.set('Vary', 'Accept-Encoding');
    } else if (!vary.contains('Accept-Encoding')) {
      context.response.headers.set('Vary', '$vary, Accept-Encoding');
    }
  }

  bool _shouldCompress(Context context) {
    int status = context.response.status;
    if (status < 200 || status >= 300) {
      return false;
    }
    if (context.response.headers == null) {
      return false;
    }
    if (context.response.headers.value('Content-Encoding') != null) {
      return false;
    }
    dynamic body = context.response.body;
    if (body == null) {
      return false;
    }
    io.ContentType contentType = context.response.headers.contentType;
    if (contentType == null || !_isCompressibleMimeType(contentType.mimeType)) {
      return false;
    }
    return _toBytes(body).length >= minSize;
  }

  bool _isCompressibleMimeType(String mimeType) {
    return mimeType.startsWith('text/') ||
        mimeType == 'application/json' ||
        mimeType == 'application/javascript' ||
        mimeType == 'application/xml' ||
        mimeType == 'application/xhtml+xml' ||
        mimeType == 'application/rss+xml' ||
        mimeType == 'application/atom+xml' ||
        mimeType == 'application/vnd.api+json' ||
        mimeType == 'image/svg+xml';
  }

  List<int> _toBytes(dynamic body) {
    if (body is List<int>) {
      return body;
    }
    if (body is String) {
      return utf8.encode(body);
    }
    return utf8.encode(body.toString());
  }

  CompressionAlgorithm _selectAlgorithm(String acceptEncoding) {
    for (CompressionAlgorithm algorithm in algorithms) {
      switch (algorithm) {
        case CompressionAlgorithm.gzip:
          if (acceptEncoding.contains('gzip')) {
            return CompressionAlgorithm.gzip;
          }
          break;
        case CompressionAlgorithm.deflate:
          if (acceptEncoding.contains('deflate')) {
            return CompressionAlgorithm.deflate;
          }
          break;
      }
    }
    return null;
  }
}