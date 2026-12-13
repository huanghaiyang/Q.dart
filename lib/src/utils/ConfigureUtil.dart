/**
 * 配置工具类，提供配置值的类型转换功能
 */
import 'dart:collection';

class ConfigureUtil {
  /**
 * 将动态类型值转换为字符串列表
 *
 * 兼容三种常见写法，避免配置「看起来生效、实际是坏值」：
 * 1. YAML 列表，每行一个值：`- a` / `- b`；
 * 2. 逗号分隔字符串：`a,b,c`；
 * 3. 解析器把列表再包一层（`[[a, b]]`），或值本身带方括号（`[a, b]`）。
 *
 * @param value 动态类型值
 * @return 字符串列表；输入为 null 时返回 null
 */
  static List<String> convertToListString(dynamic value) {
    if (value == null) return null;

    List<String> result = <String>[];

    void addItem(dynamic item) {
      if (item == null) return;
      if (item is List) {
        for (dynamic sub in item) {
          addItem(sub);
        }
        return;
      }
      String text = item.toString().trim();
      if (text.isEmpty) return;
      if (text.startsWith('[') && text.endsWith(']')) {
        text = text.substring(1, text.length - 1);
      }
      for (String part in text.split(',')) {
        String trimmed = part.trim();
        if (trimmed.isNotEmpty) {
          result.add(trimmed);
        }
      }
    }

    if (value is List) {
      for (dynamic item in value) {
        addItem(item);
      }
    } else {
      addItem(value);
    }

    // 兼容 flow 风格列表被拆成多段的情况：`[a, b]` 可能被解析成
    // 两个字符串 "[a" 与 "b]"，这里去掉首尾方括号残留。
    if (result.isNotEmpty) {
      if (result.first.startsWith('[')) {
        result[0] = result.first.substring(1);
      }
      if (result.last.endsWith(']')) {
        result[result.length - 1] = result.last.substring(0, result.last.length - 1);
      }
    }
    result.removeWhere((item) => item == null || item.trim().isEmpty);

    return result;
  }

  /**
   * 将动态类型值转换为字符串到字符串列表的映射
   * 
   * @param value 动态类型值
   * @return 字符串到字符串列表的映射，如果输入为null或不是映射则返回null
   */
  static Map<String, List<String>> convertToMapStringList(dynamic value) {
    if (value == null) return null;
    if (value is Map) {
      Map<String, List<String>> result = {};
      value.forEach((key, val) {
        if (val is List) {
          result[key.toString()] = val.map((item) => item.toString()).toList();
        }
      });
      return result;
    }
    return null;
  }

  /**
   * 解析整数类型的配置值
   * 
   * @param value 配置值
   * @param defaultValue 默认值
   * @param configName 配置名称
   * @return 解析后的整数值，如果解析失败则返回默认值
   */
  static int parseIntConfig(dynamic value, int defaultValue, String configName) {
    if (value == null) {
      return defaultValue;
    }
    
    if (value is int) {
      return value;
    } else if (value is String) {
      try {
        return int.parse(value);
      } catch (e) {
        // 解析失败，使用默认值
        print('Warning: Invalid $configName value, using default: $defaultValue');
        return defaultValue;
      }
    }
    
    return defaultValue;
  }
}