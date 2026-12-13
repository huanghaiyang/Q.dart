import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';

/// 安全工具类
/// 提供密码哈希、加密、随机数生成等安全功能
class SecurityUtils {
  static final Random _random = Random.secure();

  /// 生成安全的随机字符串
  /// 
  /// [length] 字符串长度
  static String generateSecureRandomString(int length) {
    const chars = 'abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789';
    return String.fromCharCodes(
      Iterable.generate(
        length,
        (_) => chars.codeUnitAt(_random.nextInt(chars.length)),
      ),
    );
  }

  /// 生成随机字节
  /// 
  /// [length] 字节长度
  static List<int> generateSecureRandomBytes(int length) {
    return List<int>.generate(length, (_) => _random.nextInt(256));
  }

  /// 使用 PBKDF2-HMAC-SHA256 哈希密码
  ///
  /// 结果格式：`pbkdf2_sha256$<iterations>$<salt(base64)>$<hash(base64)>`，
  /// 参数随结果一起保存，后续可以平滑提高迭代次数。
  ///
  /// [password] 密码
  /// [salt] 盐值（base64，不提供则自动生成 16 字节随机盐）
  /// [iterations] 迭代次数（默认 100000）
  static String hashPassword(String password, {String salt, int iterations = 100000}) {
    if (iterations == null || iterations < 1) {
      iterations = 100000;
    }
    List<int> saltBytes;
    if (salt == null || salt.isEmpty) {
      saltBytes = generateSecureRandomBytes(16);
    } else {
      try {
        saltBytes = base64Decode(salt);
      } catch (e) {
        // 兼容直接传明文字符串作为盐的旧用法
        saltBytes = utf8.encode(salt);
      }
    }

    List<int> derived = _pbkdf2(utf8.encode(password ?? ''), saltBytes, iterations, 32);
    return 'pbkdf2_sha256\$$iterations\$${base64Encode(saltBytes)}\$${base64Encode(derived)}';
  }

  /// PBKDF2-HMAC-SHA256（RFC 8018）
  static List<int> _pbkdf2(List<int> password, List<int> salt, int iterations, int keyLength) {
    Hmac hmac = Hmac(sha256, password);
    int blockCount = (keyLength / 32).ceil();
    List<int> output = <int>[];
    for (int block = 1; block <= blockCount; block++) {
      List<int> saltBlock = List<int>.from(salt)
        ..add((block >> 24) & 0xff)
        ..add((block >> 16) & 0xff)
        ..add((block >> 8) & 0xff)
        ..add(block & 0xff);
      List<int> u = hmac.convert(saltBlock).bytes;
      List<int> t = List<int>.from(u);
      for (int i = 1; i < iterations; i++) {
        u = hmac.convert(u).bytes;
        for (int j = 0; j < t.length; j++) {
          t[j] ^= u[j];
        }
      }
      output.addAll(t);
    }
    return output.sublist(0, keyLength);
  }

  /// 验证密码
  ///
  /// 同时支持新的 `pbkdf2_sha256$...` 格式与旧的 `salt:sha256hex` 格式，
  /// 比较过程使用恒定时间实现。
  static bool verifyPassword(String password, String hashedPassword, {int iterations}) {
    try {
      if (password == null || hashedPassword == null) return false;

      if (hashedPassword.startsWith('pbkdf2_sha256\$')) {
        List<String> parts = hashedPassword.split('\$');
        if (parts.length != 4) return false;
        int storedIterations = int.tryParse(parts[1]);
        if (storedIterations == null || storedIterations < 1) return false;
        String salt = parts[2];
        String expected = parts[3];
        String actual = hashPassword(password, salt: salt, iterations: storedIterations).split('\$')[3];
        return secureCompare(expected, actual);
      }

      // 旧格式：salt:sha256hex（保留兼容，登录成功后应迁移到 PBKDF2）
      List<String> legacy = hashedPassword.split(':');
      if (legacy.length != 2) return false;
      String salt = legacy[0];
      String expectedHash = legacy[1];
      String actualHash = _legacyIteratedSha256(password, salt, iterations ?? 10000);
      return secureCompare(expectedHash, actualHash);
    } catch (e) {
      return false;
    }
  }

  /// 旧版自造迭代 SHA-256，仅用于校验历史口令，新口令一律走 PBKDF2。
  static String _legacyIteratedSha256(String password, String salt, int iterations) {
    var digest = sha256.convert(utf8.encode(password + salt));
    for (int i = 1; i < iterations; i++) {
      digest = sha256.convert(utf8.encode(digest.toString() + salt));
    }
    return digest.toString();
  }

  /// 计算 HMAC
  /// 
  /// [data] 数据
  /// [key] 密钥
  static String hmac(String data, String key) {
    var hmac = Hmac(sha256, utf8.encode(key));
    var digest = hmac.convert(utf8.encode(data));
    return digest.toString();
  }

  /// 生成符合 RFC 4122 的 v4 UUID（版本位与变体位正确）
  static String generateUuid() {
    List<int> bytes = generateSecureRandomBytes(16);
    bytes[6] = (bytes[6] & 0x0f) | 0x40;
    bytes[8] = (bytes[8] & 0x3f) | 0x80;
    String hex = bytes.map((int b) => b.toRadixString(16).padLeft(2, '0')).join();
    return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-${hex.substring(12, 16)}-'
        '${hex.substring(16, 20)}-${hex.substring(20)}';
  }

  /// 安全地比较两个字符串（防止时序攻击）
  static bool secureCompare(String a, String b) {
    if (a == null || b == null) return false;
    if (a.length != b.length) return false;

    int result = 0;
    for (int i = 0; i < a.length; i++) {
      result |= a.codeUnitAt(i) ^ b.codeUnitAt(i);
    }

    return result == 0;
  }

  /// 转义正则表达式特殊字符
  static String escapeRegExp(String input) {
    return input.replaceAllMapped(
      RegExp(r'[.*+?^${}()|[\]\\]'),
      (match) => '\\${match.group(0)}',
    );
  }

  /// 检查密码强度
  /// 
  /// 返回密码强度等级：0-弱, 1-中等, 2-强, 3-非常强
  static int checkPasswordStrength(String password) {
    if (password == null || password.isEmpty) return 0;

    int score = 0;

    // 长度检查
    if (password.length >= 8) score++;
    if (password.length >= 12) score++;

    // 复杂度检查
    if (RegExp(r'[a-z]').hasMatch(password) && RegExp(r'[A-Z]').hasMatch(password)) {
      score++;
    }

    if (RegExp(r'[0-9]').hasMatch(password)) {
      score++;
    }

    if (RegExp(r'[!@#$%^&*(),.?":{}|<>]').hasMatch(password)) {
      score++;
    }

    // 归一化到 0-3
    if (score <= 2) return 0;
    if (score <= 3) return 1;
    if (score <= 4) return 2;
    return 3;
  }
}
