/// 配置属性解析器。
///
/// 容器不直接依赖 `ApplicationConfiguration`：测试或独立使用容器时，
/// 只需实现这两个方法即可提供 `@Value` 需要的数据源。
abstract class PropertyResolver {
  /// 读取属性；不存在返回 null
  dynamic getProperty(String key);

  /// 是否包含某个属性
  bool containsProperty(String key);

  /// 读取字符串属性，缺失时返回 [defaultValue]
  String getString(String key, {String defaultValue}) {
    dynamic value = getProperty(key);
    if (value == null) {
      return defaultValue;
    }
    return value.toString();
  }
}

/// 基于 Map 的简单实现，便于测试与独立使用。
class MapPropertyResolver implements PropertyResolver {
  final Map<String, dynamic> properties;

  MapPropertyResolver([this.properties]);

  @override
  dynamic getProperty(String key) {
    if (properties == null || key == null) {
      return null;
    }
    if (properties.containsKey(key)) {
      return properties[key];
    }
    // 支持 `server.sessionTimeout` 这种点号路径逐级下钻，
    // 直接使用 YAML 解析出来的嵌套 Map 即可，不需要额外扁平化
    dynamic current = properties;
    List<String> segments = key.split('.');
    for (String segment in segments) {
      if (current is Map && current.containsKey(segment)) {
        current = current[segment];
      } else {
        return null;
      }
    }
    return current;
  }

  @override
  bool containsProperty(String key) {
    return getProperty(key) != null;
  }

  @override
  String getString(String key, {String defaultValue}) {
    dynamic value = getProperty(key);
    if (value == null) {
      return defaultValue;
    }
    return value.toString();
  }
}