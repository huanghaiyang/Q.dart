import 'dart:mirrors';

/// 配置值类型转换。
///
/// `@Value` 拿到的是 YAML 解析后的动态值（可能是 `String`、`int`、`List`），
/// 需要按字段/参数的声明类型转换；转换失败要给出可定位的错误，
/// 而不是把一个错误类型的对象塞进字段里等运行时爆炸。
class TypeConversionException implements Exception {
  final String message;

  TypeConversionException(this.message);

  @override
  String toString() => 'TypeConversionException: $message';
}

class TypeConverter {
  /// 把 [value] 转换为 [targetType]
  ///
  /// 支持 String / int / double / num / bool / Duration / List / Set / Map
  /// 以及声明了 `values` 的 enum。
  static dynamic convert(dynamic value, Type targetType, {String hint}) {
    if (targetType == null || targetType == dynamic || targetType == Object) {
      return value;
    }
    if (value == null) {
      return null;
    }

    String where = hint == null ? '' : '（$hint）';

    if (targetType == String) {
      return value is String ? value : value.toString();
    }
    if (targetType == int) {
      if (value is int) return value;
      if (value is double) return value.toInt();
      if (value is bool) return value ? 1 : 0;
      int parsed = int.tryParse(value.toString().trim());
      if (parsed == null) {
        throw TypeConversionException('无法把 "$value" 转为 int$where');
      }
      return parsed;
    }
    if (targetType == double) {
      if (value is double) return value;
      if (value is int) return value.toDouble();
      double parsed = double.tryParse(value.toString().trim());
      if (parsed == null) {
        throw TypeConversionException('无法把 "$value" 转为 double$where');
      }
      return parsed;
    }
    if (targetType == num) {
      if (value is num) return value;
      num parsed = num.tryParse(value.toString().trim());
      if (parsed == null) {
        throw TypeConversionException('无法把 "$value" 转为 num$where');
      }
      return parsed;
    }
    if (targetType == bool) {
      if (value is bool) return value;
      String text = value.toString().trim().toLowerCase();
      if (text == 'true' || text == '1' || text == 'yes' || text == 'on') return true;
      if (text == 'false' || text == '0' || text == 'no' || text == 'off') return false;
      throw TypeConversionException('无法把 "$value" 转为 bool$where');
    }
    if (targetType == Duration) {
      return parseDuration(value, hint: hint);
    }
    if (targetType == List || targetType == Set || (targetType.toString().startsWith('List<') || targetType.toString().startsWith('Set<'))) {
      List<dynamic> items = _toList(value);
      return targetType.toString().startsWith('Set') ? items.toSet() : items;
    }
    if (targetType == Map || targetType.toString().startsWith('Map<')) {
      if (value is Map) {
        return value;
      }
      throw TypeConversionException('无法把 "$value" 转为 Map$where');
    }

    // 已经是目标类型（含 enum 值）直接返回，避免走到按名转换再失败
    if (value.runtimeType == targetType) {
      return value;
    }

    // enum：按 values 里的标识符匹配（`Color.red` / `red` 都接受）。
    // 只有目标确实是 enum 才走这条路径；否则保持原值，
    // 不能把「DateTime 没有 values」当成转换失败抛给使用者。
    if (_isEnumType(targetType)) {
      return _enumValue(targetType, value.toString(), hint: hint);
    }

    // 无法判断的类型不做强转，交给调用方；避免静默产生错误类型
    return value;
  }

  /// 目标类型是否是 enum（反射失败按否处理）
  static bool _isEnumType(Type targetType) {
    try {
      return reflectClass(targetType).isEnum == true;
    } catch (e) {
      return false;
    }
  }

  /// 把字符串/列表统一成 `List`
  static List<dynamic> _toList(dynamic value) {
    if (value is List) {
      return List.from(value);
    }
    if (value is Set) {
      return List.from(value);
    }
    String text = value.toString().trim();
    if (text.startsWith('[') && text.endsWith(']')) {
      text = text.substring(1, text.length - 1);
    }
    List<dynamic> result = <dynamic>[];
    for (String part in text.split(',')) {
      String trimmed = part.trim();
      if (trimmed.isNotEmpty) {
        result.add(trimmed);
      }
    }
    return result;
  }

  /// 解析 `500ms` / `5s` / `2m` / `1h` / 纯数字（按毫秒）
  static Duration parseDuration(dynamic value, {String hint}) {
    if (value is Duration) {
      return value;
    }
    if (value is int) {
      return Duration(milliseconds: value);
    }
    String text = value.toString().trim().toLowerCase();
    if (text.isEmpty) {
      throw TypeConversionException('Duration 配置为空${hint == null ? "" : "（$hint）"}');
    }
    RegExp pattern = RegExp(r'^(\d+(?:\.\d+)?)(ms|s|m|h|d)?$');
    Match match = pattern.firstMatch(text);
    if (match == null) {
      throw TypeConversionException(
          '无法把 "$value" 解析为 Duration${hint == null ? "" : "（$hint）"}；'
          '支持格式：500ms / 5s / 2m / 1h / 1d 或纯数字（毫秒）');
    }
    double number = double.parse(match.group(1));
    String unit = match.group(2) ?? 'ms';
    switch (unit) {
      case 'ms':
        return Duration(microseconds: (number * 1000).round());
      case 's':
        return Duration(milliseconds: (number * 1000).round());
      case 'm':
        return Duration(seconds: (number * 60).round());
      case 'h':
        return Duration(minutes: (number * 60).round());
      case 'd':
        return Duration(hours: (number * 24).round());
    }
    throw TypeConversionException('未知 Duration 单位 "$unit"');
  }

  /// 按名称取 enum 值
  static dynamic _enumValue(Type targetType, String name, {String hint}) {
    if (name == null) {
      return null;
    }
    var classMirror;
    try {
      classMirror = reflectClass(targetType);
    } catch (e) {
      throw TypeConversionException('类型 $targetType 不可反射，无法按名称转换');
    }
    if (classMirror.isEnum != true) {
      throw TypeConversionException('$targetType 不是枚举');
    }
    var valuesMirror = classMirror.getField(const Symbol('values'));
    List<dynamic> values = valuesMirror.reflectee as List<dynamic>;
    String expected = name.trim();
    for (dynamic item in values) {
      String itemName = item.toString();
      int dot = itemName.lastIndexOf('.');
      if (dot >= 0) {
        itemName = itemName.substring(dot + 1);
      }
      if (itemName == expected) {
        return item;
      }
    }
    List<String> allowed = values.map((dynamic item) {
      String itemName = item.toString();
      int dot = itemName.lastIndexOf('.');
      return dot >= 0 ? itemName.substring(dot + 1) : itemName;
    }).toList();
    throw TypeConversionException(
        '枚举 $targetType 没有值 "$expected"${hint == null ? "" : "（$hint）"}；可选：${allowed.join(" / ")}');
  }
}