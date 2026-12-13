import 'package:Q/src/validation/ValidationException.dart';

/// 轻量参数校验器
///
/// 每个字段一条链，链上第一个不通过的规则记录错误后短路，
/// 避免同一个字段刷出一串互相重叠的提示（"不能为空" + "长度不足"）。
///
/// ```dart
/// Map body = context.request.data;
/// Validator validator = Validator();
/// validator.check('name', body['name']).required().minLength(2).maxLength(20);
/// validator.check('age', body['age']).required().integer().range(1, 150);
/// validator.check('email', body['email']).email();
/// validator.throwIfInvalid(); // 失败抛 ValidationException -> 400
/// ```
class Validator {
  final Map<String, List<String>> _errors = <String, List<String>>{};

  Map<String, List<String>> get errors => _errors;

  bool get isValid => _errors.isEmpty;

  /// 为一个字段开一条校验链
  FieldCheck check(String field, dynamic value) {
    return FieldCheck(field, value, this);
  }

  void _addError(String field, String message) {
    List<String> list = _errors[field];
    if (list == null) {
      list = <String>[];
      _errors[field] = list;
    }
    list.add(message);
  }

  /// 校验失败时抛出异常（框架映射成 400）
  void throwIfInvalid() {
    if (!isValid) {
      throw ValidationException(_errors);
    }
  }

  /// 校验失败时返回错误 Map，否则 null；适合在 handler 里自行决定响应
  Map<String, List<String>> errorsOrNull() => isValid ? null : _errors;
}

/// 单个字段的校验链
class FieldCheck {
  final String field;
  final dynamic value;
  final Validator _validator;
  bool _stopped = false;

  FieldCheck(this.field, this.value, this._validator);

  void _fail(String message) {
    if (_stopped) {
      return;
    }
    _stopped = true;
    _validator._addError(field, message);
  }

  bool get _isBlank => value == null || (value is String && value.trim().isEmpty);

  /// 必填（null 或空白字符串都算缺失）
  FieldCheck required([String message]) {
    if (_isBlank) {
      _fail(message ?? '不能为空');
    }
    return this;
  }

  /// 必须是字符串
  FieldCheck string([String message]) {
    if (_stopped || value == null) {
      return this;
    }
    if (value is! String) {
      _fail(message ?? '必须是字符串');
    }
    return this;
  }

  /// 可转成整数（int 或数字字符串）
  FieldCheck integer([String message]) {
    if (_stopped || value == null) {
      return this;
    }
    if (value is int) {
      return this;
    }
    if (value is double && value == value.truncateToDouble()) {
      return this;
    }
    if (value is String && int.tryParse(value.trim()) != null) {
      return this;
    }
    _fail(message ?? '必须是整数');
    return this;
  }

  /// 可转成数字
  FieldCheck number([String message]) {
    if (_stopped || value == null) {
      return this;
    }
    if (value is num) {
      return this;
    }
    if (value is String && num.tryParse(value.trim()) != null) {
      return this;
    }
    _fail(message ?? '必须是数字');
    return this;
  }

  /// 布尔值（bool 或 "true"/"false"）
  FieldCheck boolean([String message]) {
    if (_stopped || value == null) {
      return this;
    }
    if (value is bool) {
      return this;
    }
    if (value is String) {
      String lower = value.trim().toLowerCase();
      if (lower == 'true' || lower == 'false' || lower == '1' || lower == '0') {
        return this;
      }
    }
    _fail(message ?? '必须是布尔值');
    return this;
  }

  /// 最短长度（字符串长度或集合元素个数）
  FieldCheck minLength(int min, [String message]) {
    int length = _length();
    if (!_stopped && length != null && length < min) {
      _fail(message ?? '长度不能小于 $min');
    }
    return this;
  }

  /// 最大长度
  FieldCheck maxLength(int max, [String message]) {
    int length = _length();
    if (!_stopped && length != null && length > max) {
      _fail(message ?? '长度不能大于 $max');
    }
    return this;
  }

  /// 数值区间（含端点）
  FieldCheck range(num min, num max, [String message]) {
    if (_stopped || value == null) {
      return this;
    }
    num parsed = _asNum();
    if (parsed == null) {
      return this;
    }
    if (parsed < min || parsed > max) {
      _fail(message ?? '必须在 $min 到 $max 之间');
    }
    return this;
  }

  /// 正则匹配
  FieldCheck pattern(RegExp regExp, [String message]) {
    if (_stopped || value == null) {
      return this;
    }
    if (!regExp.hasMatch(value.toString())) {
      _fail(message ?? '格式不正确');
    }
    return this;
  }

  /// 邮箱（宽松校验：本地部分@域名.tld）
  FieldCheck email([String message]) {
    return pattern(RegExp(r'^[\w.+-]+@[\w-]+\.[\w.-]+$'), message ?? '邮箱格式不正确');
  }

  /// 枚举取值
  FieldCheck oneOf(List<dynamic> allowed, [String message]) {
    if (_stopped || value == null) {
      return this;
    }
    if (!allowed.contains(value)) {
      _fail(message ?? '必须是 ${allowed.join("/")} 之一');
    }
    return this;
  }

  int _length() {
    if (_stopped || value == null) {
      return null;
    }
    if (value is String) {
      return value.length;
    }
    if (value is List) {
      return value.length;
    }
    if (value is Map) {
      return value.length;
    }
    return null;
  }

  num _asNum() {
    if (value is num) {
      return value;
    }
    if (value is String) {
      return num.tryParse(value.trim());
    }
    return null;
  }
}