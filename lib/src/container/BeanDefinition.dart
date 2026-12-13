import 'package:Q/src/container/BeanContainer.dart';
import 'package:Q/src/container/BeanScope.dart';

/// 创建 Bean 实例的工厂函数。
///
/// 由 [BeanDefinition] 携带：容器只负责「什么时候创建、缓存还是每次新建、
/// 依赖怎么找」，具体怎么 new 出来交给工厂（组件扫描会给出支持
/// 构造器注入 / 字段注入 / @Value 的反射工厂）。
typedef BeanFactory = dynamic Function(BeanContainer container);

/// Bean 的元数据定义。
///
/// 一个定义描述「如何得到一个对象」，而不是对象本身：
/// 名称、类型、作用域、工厂、初始化/销毁方法、是否 primary、
/// 以及仅供反射工厂使用的注入提示。
class BeanDefinition {
  /// 容器内唯一名称（默认由类名首字母小写得到）
  final String name;

  /// 对外暴露的类型（注入时按它匹配，通常是接口或父类）
  final Type type;

  /// 实际实例化类型；为空表示与 [type] 相同
  final Type implementationType;

  /// 实例工厂；为空时容器会尝试无参构造
  final BeanFactory factory;

  /// 作用域
  final BeanScope scope;

  /// 是否懒加载：true 时首次 getBean 才创建
  final bool lazy;

  /// 同类型多个候选时的优先者
  final bool primary;

  /// 排序值，越小越靠前（`getBeansOfType` 用它稳定顺序）
  final int order;

  /// 限定符，配合 `getBean(Type, name: ...)` 做精确选择
  final List<String> qualifiers;

  /// 显式依赖：这些 Bean 必须先创建（用于「不体现在构造参数里」的依赖）
  final List<String> dependsOn;

  /// 创建完成后调用的无参方法名（@PostConstruct）
  final String initMethod;

  /// 容器关闭时调用的无参方法名（@PreDestroy）
  final String destroyMethod;

  /// 字段名 -> 配置键（@Value），由反射工厂使用
  final Map<String, String> valueHints;

  /// 字段名 -> 限定符（@Autowired + @Qualifier），由反射工厂使用
  final Map<String, String> autowiredHints;

  /// 诊断用：来源（类名或调用方描述）
  final String source;

  const BeanDefinition({
    this.name,
    this.type,
    this.implementationType,
    this.factory,
    this.scope = BeanScope.SINGLETON,
    this.lazy = false,
    this.primary = false,
    this.order = 0,
    this.qualifiers,
    this.dependsOn,
    this.initMethod,
    this.destroyMethod,
    this.valueHints,
    this.autowiredHints,
    this.source,
  });

  /// 实际实例化类型
  Type get effectiveType => implementationType ?? type;

  /// 是否为单例
  bool get isSingleton => scope == BeanScope.SINGLETON;

  /// 是否有工厂
  bool get hasFactory => factory != null;

  /// 是否带某个限定符
  bool hasQualifier(String qualifier) {
    if (qualifier == null || qualifiers == null) {
      return false;
    }
    return qualifiers.contains(qualifier);
  }

  /// 生成一个只改部分字段的新定义（避免到处写 builder）
  BeanDefinition copyWith({
    String name,
    Type type,
    Type implementationType,
    BeanFactory factory,
    BeanScope scope,
    bool lazy,
    bool primary,
    int order,
    List<String> qualifiers,
    List<String> dependsOn,
    String initMethod,
    String destroyMethod,
    Map<String, String> valueHints,
    Map<String, String> autowiredHints,
    String source,
  }) {
    return BeanDefinition(
      name: name ?? this.name,
      type: type ?? this.type,
      implementationType: implementationType ?? this.implementationType,
      factory: factory ?? this.factory,
      scope: scope ?? this.scope,
      lazy: lazy ?? this.lazy,
      primary: primary ?? this.primary,
      order: order ?? this.order,
      qualifiers: qualifiers ?? this.qualifiers,
      dependsOn: dependsOn ?? this.dependsOn,
      initMethod: initMethod ?? this.initMethod,
      destroyMethod: destroyMethod ?? this.destroyMethod,
      valueHints: valueHints ?? this.valueHints,
      autowiredHints: autowiredHints ?? this.autowiredHints,
      source: source ?? this.source,
    );
  }

  @override
  String toString() {
    return 'BeanDefinition(name=$name, type=$type, scope=${scope.toString().split(".").last}'
        '${primary ? ", primary" : ""}${lazy ? ", lazy" : ""})';
  }
}

/// [BeanDefinition] 的链式构造器。
///
/// ```dart
/// BeanDefinitionBuilder()
///   .withName('userService')
///   .withType(UserService)
///   .withFactory((c) => UserService(c.getBean(UserRepository)))
///   .lazyLoad()
///   .build();
/// ```
class BeanDefinitionBuilder {
  String _name;
  Type _type;
  Type _implementationType;
  BeanFactory _factory;
  BeanScope _scope = BeanScope.SINGLETON;
  bool _lazy = false;
  bool _primary = false;
  int _order = 0;
  List<String> _qualifiers;
  List<String> _dependsOn;
  String _initMethod;
  String _destroyMethod;
  Map<String, String> _valueHints;
  Map<String, String> _autowiredHints;
  String _source;

  BeanDefinitionBuilder withName(String name) {
    _name = name;
    return this;
  }

  BeanDefinitionBuilder withType(Type type) {
    _type = type;
    return this;
  }

  BeanDefinitionBuilder withImplementationType(Type implementationType) {
    _implementationType = implementationType;
    return this;
  }

  BeanDefinitionBuilder withFactory(BeanFactory factory) {
    _factory = factory;
    return this;
  }

  BeanDefinitionBuilder withScope(BeanScope scope) {
    _scope = scope;
    return this;
  }

  /// 原型作用域
  BeanDefinitionBuilder prototype() {
    _scope = BeanScope.PROTOTYPE;
    return this;
  }

  BeanDefinitionBuilder lazyLoad() {
    _lazy = true;
    return this;
  }

  BeanDefinitionBuilder asPrimary() {
    _primary = true;
    return this;
  }

  /// 按条件设置 primary（语言版本过低没有 extension，用普通方法替代）
  BeanDefinitionBuilder withPrimaryFlag(bool primary) {
    _primary = primary == true;
    return this;
  }

  BeanDefinitionBuilder withOrder(int order) {
    _order = order;
    return this;
  }

  BeanDefinitionBuilder withQualifiers(List<String> qualifiers) {
    _qualifiers = qualifiers;
    return this;
  }

  BeanDefinitionBuilder dependsOnBeans(List<String> dependsOn) {
    _dependsOn = dependsOn;
    return this;
  }

  BeanDefinitionBuilder withInitMethod(String initMethod) {
    _initMethod = initMethod;
    return this;
  }

  BeanDefinitionBuilder withDestroyMethod(String destroyMethod) {
    _destroyMethod = destroyMethod;
    return this;
  }

  BeanDefinitionBuilder withValueHints(Map<String, String> valueHints) {
    _valueHints = valueHints;
    return this;
  }

  BeanDefinitionBuilder withAutowiredHints(Map<String, String> autowiredHints) {
    _autowiredHints = autowiredHints;
    return this;
  }

  BeanDefinitionBuilder from(String source) {
    _source = source;
    return this;
  }

  BeanDefinition build() {
    return BeanDefinition(
      name: _name,
      type: _type,
      implementationType: _implementationType,
      factory: _factory,
      scope: _scope,
      lazy: _lazy,
      primary: _primary,
      order: _order,
      qualifiers: _qualifiers,
      dependsOn: _dependsOn,
      initMethod: _initMethod,
      destroyMethod: _destroyMethod,
      valueHints: _valueHints,
      autowiredHints: _autowiredHints,
      source: _source,
    );
  }
}