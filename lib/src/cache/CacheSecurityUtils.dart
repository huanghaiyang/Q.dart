import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

/// 缓存安全工具类
///
/// 加密实现：HMAC-SHA256 计数器模式（CTR）产生密钥流 + HMAC-SHA256 认证标签
/// （Encrypt-then-MAC）。只依赖 `package:crypto`，不引入额外依赖，但提供真正的
/// 机密性与完整性：没有密钥无法还原明文，篡改密文会导致标签校验失败。
class CacheSecurityUtils {
  static final Random _secureRandom = Random.secure();

  /// 加密结果版本前缀，便于后续算法升级与旧数据兼容
  static const String VERSION_PREFIX = 'v2:';

  /// 旧版 `base64(salt:md5:data)` 结果没有前缀，仅用于读取历史缓存

  /// 对缓存键进行安全处理。
  ///
  /// 安全字符原样保留；一旦需要替换或截断，改用完整 key 的 SHA-256，
  /// 避免 `a/b` 与 `a_b`、超长 key 截断后互相碰撞导致的跨用户串读。
  static String sanitizeKey(String key) {
    if (key == null) return '';
    String raw = key.toString();
    bool needsRewrite = raw.length > 100 || RegExp(r'[<>"/\\\u0000-\u001f]').hasMatch(raw);
    if (!needsRewrite) return raw;
    return 'sha256:${sha256.convert(utf8.encode(raw))}';
  }

  /// 生成安全的缓存键
  static String generateSafeKey(String prefix, String input) {
    final hash = sha256.convert(utf8.encode(input ?? '')).toString();
    return '$prefix:$hash';
  }

  /// 检查数据是否敏感（保留给业务做脱敏判断，不再作为加密开关）
  static bool isSensitiveData(dynamic data) {
    if (data is String) {
      final patterns = [
        RegExp(r'^[0-9]{16,19}$'), // 信用卡号
        RegExp(r'^[0-9]{3,4}$'), // CVV
        RegExp(r'^[A-Za-z0-9._%+-]+@[A-Za-z0-9.-]+\.[A-Z|a-z]{2,}$'), // 邮箱
        RegExp(r'^\d{4}-\d{2}-\d{2}$'), // 日期
        RegExp(r'^[0-9]{9,12}$'), // 手机号
      ];
      return patterns.any((pattern) => pattern.hasMatch(data));
    }
    return false;
  }

  /// 生成随机盐值（base64，16 字节，使用密码学安全随机源）
  static String generateSalt() {
    return base64Encode(_randomBytes(16));
  }

  /// 加密。返回 `v2:base64(salt|nonce|tag|ciphertext)`。
  static String encrypt(String data, String key) {
    if (data == null) return null;
    if (key == null || key.isEmpty) {
      throw ArgumentError('缓存加密必须配置非空密钥（encryptionKey）');
    }
    List<int> keyBytes = utf8.encode(key);
    List<int> salt = _randomBytes(16);
    List<int> nonce = _randomBytes(16);
    List<int> encKey = _deriveKey(keyBytes, salt, 1);
    List<int> macKey = _deriveKey(keyBytes, salt, 2);

    List<int> plain = utf8.encode(data);
    List<int> cipher = _xorKeystream(plain, encKey, nonce);
    List<int> tag = Hmac(sha256, macKey).convert(<int>[...nonce, ...cipher]).bytes;

    return '$VERSION_PREFIX${base64Encode(<int>[...salt, ...nonce, ...tag, ...cipher])}';
  }

  /// 解密。认证失败、格式非法或密钥错误时返回 null。
  static String decrypt(String encrypted, String key) {
    try {
      if (encrypted == null || key == null || key.isEmpty) return null;
      if (!encrypted.startsWith(VERSION_PREFIX)) {
        return _decryptLegacy(encrypted, key);
      }
      List<int> payload = base64Decode(encrypted.substring(VERSION_PREFIX.length));
      if (payload.length < 16 + 16 + 32) return null;

      List<int> salt = payload.sublist(0, 16);
      List<int> nonce = payload.sublist(16, 32);
      List<int> tag = payload.sublist(32, 64);
      List<int> cipher = payload.sublist(64);

      List<int> keyBytes = utf8.encode(key);
      List<int> macKey = _deriveKey(keyBytes, salt, 2);
      List<int> expectedTag = Hmac(sha256, macKey).convert(<int>[...nonce, ...cipher]).bytes;
      if (!_constantTimeEquals(tag, expectedTag)) return null;

      List<int> encKey = _deriveKey(keyBytes, salt, 1);
      List<int> plain = _xorKeystream(cipher, encKey, nonce);
      return utf8.decode(plain, allowMalformed: true);
    } catch (e) {
      return null;
    }
  }

  /// 读取旧版 `base64(salt:md5:data)` 数据，只兼容历史缓存，不再写入该格式。
  static String _decryptLegacy(String encrypted, String key) {
    try {
      final decoded = utf8.decode(base64Decode(encrypted));
      final parts = decoded.split(':');
      if (parts.length < 3) return null;
      final salt = parts[0];
      final hash = parts[1];
      final data = parts.sublist(2).join(':');
      final expectedHash = md5.convert(utf8.encode('$salt:$data' + key)).toString();
      if (!_constantTimeEqualsStr(hash, expectedHash)) return null;
      return data;
    } catch (e) {
      return null;
    }
  }

  static List<int> _randomBytes(int length) {
    return List<int>.generate(length, (_) => _secureRandom.nextInt(256));
  }

  /// 由主密钥派生用途独立的子密钥（HMAC(key, salt || purpose)）
  static List<int> _deriveKey(List<int> key, List<int> salt, int purpose) {
    return Hmac(sha256, key).convert(<int>[...salt, purpose]).bytes;
  }

  /// HMAC-SHA256 计数器模式密钥流
  static List<int> _xorKeystream(List<int> input, List<int> encKey, List<int> nonce) {
    Uint8List output = Uint8List(input.length);
    Hmac hmac = Hmac(sha256, encKey);
    int blockIndex = 0;
    int offset = 0;
    while (offset < input.length) {
      List<int> counter = <int>[
        (blockIndex >> 24) & 0xff,
        (blockIndex >> 16) & 0xff,
        (blockIndex >> 8) & 0xff,
        blockIndex & 0xff,
      ];
      List<int> block = hmac.convert(<int>[...nonce, ...counter]).bytes;
      for (int i = 0; i < block.length && offset < input.length; i++, offset++) {
        output[offset] = input[offset] ^ block[i];
      }
      blockIndex++;
    }
    return output;
  }

  static bool _constantTimeEquals(List<int> a, List<int> b) {
    if (a == null || b == null || a.length != b.length) return false;
    int result = 0;
    for (int i = 0; i < a.length; i++) {
      result |= a[i] ^ b[i];
    }
    return result == 0;
  }

  static bool _constantTimeEqualsStr(String a, String b) {
    if (a == null || b == null || a.length != b.length) return false;
    int result = 0;
    for (int i = 0; i < a.length; i++) {
      result |= a.codeUnitAt(i) ^ b.codeUnitAt(i);
    }
    return result == 0;
  }
}