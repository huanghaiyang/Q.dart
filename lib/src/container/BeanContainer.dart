import 'package:Q/src/container/BeanDefinition.dart';
import 'package:Q/src/container/PropertyResolver.dart';

/// 只读容器接口：给依赖方（工厂、业务代码）用，避免拿到注册能力。
abstract class BeanContainer {
  /// 父容器；当前容器找不到时向上查找（模块化/多上下文）
  BeanContainer get parent;

  /// 配置解析器；`@Value` 注入用它读配置
  PropertyResolver get propertyResolver;

  /// 按名称或类型获取 Bean。
  ///
  /// [key] 可以是 `String`（名称）或 `Type`；
  /// [required] 为 false 时找不到返回 null，否则抛 `NoSuchBeanException`。
  dynamic getBean(dynamic key, {bool required = true});

  /// 按名称 + 类型获取（名称用于在同类型候选中精确选择）
  dynamic getBeanByNameAndType(String name, Type type, {bool required = true});

  /// 按类型取全部候选，按 [BeanDefinition.order] 升序
  List<dynamic> getBeansOfType(Type type);

  /// 是否包含某个名称的 Bean
  bool containsBean(String name);

  /// 是否包含某个类型的 Bean
  bool containsType(Type type);

  /// 所有已注册名称
  List<String> getBeanNames();

  /// 所有已注册定义
  List<BeanDefinition> getBeanDefinitions();
}