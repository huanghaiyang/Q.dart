import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:Q/Q.dart';
import 'package:Q/src/exception/PayloadTooLargeException.dart';
import 'package:Q/src/utils/ListUtil.dart';

class RequestUtil {
  /// 兜底上限：容器未初始化或没配置时使用 10MB。
  static const int DEFAULT_MAX_REQUEST_BODY_BYTES = 10 * 1024 * 1024;

  /// 当前生效的请求体上限，取自 `server.maxRequestBodySize`。
  static int get maxRequestBodyBytes {
    try {
      ApplicationContext applicationContext = Application.getApplicationContext();
      int configured = applicationContext?.configuration?.serverConfigure?.maxRequestBodySize;
      if (configured != null && configured > 0) {
        return configured;
      }
    } catch (e) {
      // 应用尚未初始化：回落到默认值
    }
    return DEFAULT_MAX_REQUEST_BODY_BYTES;
  }

  /// 获取请求体的字节数据
  ///
  /// 读取过程中按累计字节数校验上限，防止分块上传（chunked）绕过
  /// `Content-Length` 检查；超限时抛出 [PayloadTooLargeException]。
  static Future<Uint8List> getRequestBodyBytes(HttpRequest req, {int maxBytes}) async {
    if (req == null) {
      return Uint8List(0);
    }
    int limit = maxBytes == null || maxBytes <= 0 ? maxRequestBodyBytes : maxBytes;

    // 声明了长度就先拒绝，避免无谓地读完整个包
    int declared = req.contentLength;
    if (declared != null && declared > limit) {
      throw PayloadTooLargeException(limit: limit, actual: declared);
    }

    List<List<int>> byteArrays = <List<int>>[];
    int total = 0;
    bool overflow = false;
    // 溢出后继续把剩余字节读掉（丢弃），否则半读的连接无法复用，
    // 客户端会看到「连接在响应头之前被关闭」；但也不能无限读，设一个上限。
    int drainCap = limit * 2 + 1024 * 1024;
    await for (List<int> chunk in req) {
      total += chunk.length;
      if (!overflow && total > limit) {
        overflow = true;
        byteArrays.clear();
      }
      if (!overflow) {
        byteArrays.add(chunk);
      }
      if (total > drainCap) {
        break;
      }
    }
    if (overflow) {
      throw PayloadTooLargeException(limit: limit, actual: total);
    }
    List<int> concatenated = concat(byteArrays);
    return Uint8List.fromList(concatenated);
  }

  /// 获取请求体的字符串数据（按 UTF-8 解码，畸形字节用替换字符兜底）
  static Future<String> getRequestBodyString(HttpRequest req, {int maxBytes}) async {
    Uint8List bytes = await getRequestBodyBytes(req, maxBytes: maxBytes);
    return utf8.decode(bytes, allowMalformed: true);
  }
}