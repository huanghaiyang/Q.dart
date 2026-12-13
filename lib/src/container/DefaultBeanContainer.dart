import 'dart:mirrors';

import 'package:Q/src/container/BeanContainer.dart';
import 'package:Q/src/container/BeanDefinition.dart';
import 'package:Q/src/container/BeanScope.dart';
import 'package:Q/src/container/ContainerException.dart';
import 'package:Q/src/container/PropertyResolver.dart';

/// 默认容器实现：注册表 + 单例缓存 + 依赖解析 + 生命周期。
///
/// 设计取舍：
/// * 创建是**同步**的。Dart 里异步构造 Bean 会让循环依赖、失败回滚都变得
///   不确定，因此工厂必须是同步函数；需要异步初始化的资源请放在
///   `@PostConstruct` 之外，由应用显式 await。
/// * 依赖解析按**类型**匹配（含子类型）；同名多候选时按 primary →
///   精确类型 → 名称顺序决策，仍不唯一就抛异常而不是随便挑一个。
/// * 循环依赖直接抛 [CircularDependencyException] 并带上链路，
///   不做「提前暴露半成品」的兜底——半初始化对象比启动失败更难查。
class DefaultBeanContainer implements BeanContainer {
  final BeanContainer _parent;

  @override
  final PropertyResolver propertyResolver;
  final bool allowOverride;

  final Map<String, BeanDefinition> _definitions = <String, BeanDefinition>{};
  final Map<String, dynamic> _singletons = <String, dynamic>{};
  final List<String> _creationOrder = <String>[];
  final List<String> _creationStack = <String>[];
  final List<String> _destroyedOrder = <String>[];

  bool _closed = false;

  DefaultBeanContainer({
    BeanContainer parent,
    this.propertyResolver,
    this.allowOverride = false,
  }) : _parent = parent;

  @override
  BeanContainer get parent => _parent;

  @override
  bool containsBean(String name) {
    if (name == null) {
      return false;
    }
    if (_definitions.containsKey(name) || _singletons.containsKey(name)) {
      return true;
    }
    return _parent != null && _parent.containsBean(name);
  }

  @override
  bool containsType(Type type) {
    if (type == null) {
      return false;
    }
    for (String name in _definitions.keys) {
      if (_typeMatches(_definitions[name].effectiveType, type)) {
        return true;
      }
    }
    return _parent != null && _parent.containsType(type);
  }

  @override
  List<String> getBeanNames() {
    List<String> names = List.from(_definitions.keys);
    if (_parent != null) {
      for (String name in _parent.getBeanNames()) {
        if (!names.contains(name)) {
          names.add(name);
        }
      }
    }
    return names;
  }

  @override
  List<BeanDefinition> getBeanDefinitions() {
    return List.unmodifiable(_definitions.values.toList());
  }

  /// 已创建的单例名称（诊断用）
  List<String> get singletonNames => List.unmodifiable(_singletons.keys.toList());

  /// 注册一个 Bean 定义
  void registerDefinition(BeanDefinition definition) {
    if (definition == null || definition.name == null || definition.name.isEmpty) {
      throw BeanDefinitionException('Bean 定义缺少名称');
    }
    if (definition.type == null && definition.implementationType == null) {
      throw BeanDefinitionException('Bean "${definition.name}" 缺少类型',
          beanName: definition.name);
    }
    bool exists = _definitions.containsKey(definition.name) || _singletons.containsKey(definition.name);
    if (exists && !allowOverride) {
      throw BeanDefinitionException(
          'Bean 名称 "${definition.name}" 已存在；如确需覆盖请构造容器时设置 allowOverride: true',
          beanName: definition.name);
    }
    _definitions[definition.name] = definition;
    if (exists) {
      // 覆盖时清掉旧单例，避免拿到上一版实例
      _singletons.remove(definition.name);
      _creationOrder.remove(definition.name);
    }
    if (!definition.lazy && definition.isSingleton) {
      // 非懒加载单例：注册即创建，让装配错误在启动阶段暴露。
      // 原型作用域不能在这里预热——创建出来的实例没人持有，
      // 只会白白执行一次构造器（还会污染静态计数/副作用）。
      getBean(definition.name);
    }
  }

  /// 注册一个现成实例（单例）
  void registerBeanInstance(dynamic instance, {String name, Type type, bool primary = false, int order = 0}) {
    if (instance == null) {
      throw BeanDefinitionException('不能注册 null 实例');
    }
    Type instanceType = type ?? instance.runtimeType;
    String beanName = name ?? defaultBeanName(instanceType);
    BeanDefinition definition = BeanDefinition(
      name: beanName,
      type: instanceType,
      factory: (BeanContainer container) => instance,
      primary: primary,
      order: order,
      source: 'registerBeanInstance',
    );
    registerDefinition(definition);
  }

  /// 按类型注册（无参构造 + 反射字段注入）
  void registerBeanType(Type type, {String name, bool primary = false, int order = 0, BeanScope scope = BeanScope.SINGLETON}) {
    if (type == null) {
      throw BeanDefinitionException('registerBeanType 需要类型');
    }
    String beanName = name ?? defaultBeanName(type);
    BeanDefinition definition = BeanDefinition(
      name: beanName,
      type: type,
      implementationType: type,
      scope: scope,
      primary: primary,
      order: order,
      source: 'registerBeanType',
    );
    registerDefinition(definition);
  }

  @override
  dynamic getBean(dynamic key, {bool required = true}) {
    if (key == null) {
      if (required) {
        throw NoSuchBeanException(name: 'null');
      }
      return null;
    }
    if (key is String) {
      return _getByName(key, required: required);
    }
    if (key is Type) {
      return _getByType(key, required: required);
    }
    throw BeanDefinitionException('getBean 只接受 String（名称）或 Type（类型），收到 ${key.runtimeType}');
  }

  @override
  dynamic getBeanByNameAndType(String name, Type type, {bool required = true}) {
    dynamic bean = getBean(name, required: false);
    if (bean == null) {
      if (required) {
        throw NoSuchBeanException(name: name);
      }
      return null;
    }
    if (type != null && !_instanceMatches(bean, type)) {
      if (required) {
        throw NoSuchBeanException(name: name, type: type.toString());
      }
      return null;
    }
    return bean;
  }

  @override
  List<dynamic> getBeansOfType(Type type) {
    List<BeanDefinition> matched = <BeanDefinition>[];
    for (BeanDefinition definition in _definitions.values) {
      if (_typeMatches(definition.effectiveType, type) || _typeMatches(definition.type, type)) {
        matched.add(definition);
      }
    }
    matched.sort((BeanDefinition a, BeanDefinition b) {
      int byOrder = a.order.compareTo(b.order);
      if (byOrder != 0) return byOrder;
      return a.name.compareTo(b.name);
    });
    List<dynamic> beans = <dynamic>[];
    for (BeanDefinition definition in matched) {
      beans.add(getBean(definition.name));
    }
    if (beans.isEmpty && _parent != null) {
      return _parent.getBeansOfType(type);
    }
    return beans;
  }

  dynamic _getByName(String name, {bool required = true}) {
    if (_closed) {
      throw ContainerException('容器已关闭，无法获取 Bean "$name"');
    }
    if (_singletons.containsKey(name)) {
      return _singletons[name];
    }
    BeanDefinition definition = _definitions[name];
    if (definition == null) {
      if (_parent != null && _parent.containsBean(name)) {
        return _parent.getBean(name);
      }
      if (required) {
        throw NoSuchBeanException(name: name);
      }
      return null;
    }
    return _create(definition);
  }

  dynamic _getByType(Type type, {bool required = true}) {
    List<BeanDefinition> candidates = <BeanDefinition>[];
    for (BeanDefinition definition in _definitions.values) {
      if (_typeMatches(definition.effectiveType, type) || _typeMatches(definition.type, type)) {
        candidates.add(definition);
      }
    }

    if (candidates.isEmpty) {
      if (_parent != null && _parent.containsType(type)) {
        return _parent.getBean(type);
      }
      if (required) {
        throw NoSuchBeanException(type: type.toString());
      }
      return null;
    }

    if (candidates.length == 1) {
      return _getByName(candidates.single.name);
    }

    List<BeanDefinition> primaries =
        candidates.where((BeanDefinition definition) => definition.primary).toList();
    if (primaries.length == 1) {
      return _getByName(primaries.single.name);
    }

    List<BeanDefinition> exact = candidates
        .where((BeanDefinition definition) => definition.effectiveType == type)
        .toList();
    if (exact.length == 1) {
      return _getByName(exact.single.name);
    }

    List<String> names = candidates.map((BeanDefinition definition) => definition.name).toList();
    throw NoUniqueBeanException(type: type.toString(), candidates: names);
  }

  dynamic _create(BeanDefinition definition) {
    if (_creationStack.contains(definition.name)) {
      List<String> chain = List.from(_creationStack);
      chain.add(definition.name);
      throw CircularDependencyException(chain);
    }

    _creationStack.add(definition.name);
    dynamic instance;
    try {
      instance = definition.hasFactory
          ? definition.factory(this)
          : _instantiateWithoutFactory(definition);
      if (instance == null) {
        throw BeanCreationException(definition.name, '工厂返回了 null');
      }
      _invokeInitMethod(definition, instance);
    } catch (e) {
      if (e is ContainerException) {
        rethrow;
      }
      throw BeanCreationException(definition.name, e);
    } finally {
      _creationStack.remove(definition.name);
    }

    if (definition.isSingleton) {
      _singletons[definition.name] = instance;
      if (!_creationOrder.contains(definition.name)) {
        _creationOrder.add(definition.name);
      }
    }
    return instance;
  }

  dynamic _instantiateWithoutFactory(BeanDefinition definition) {
    Type type = definition.effectiveType;
    ClassMirror classMirror;
    try {
      classMirror = reflectClass(type);
    } catch (e) {
      throw BeanCreationException(definition.name, '类型 $type 无法反射（缺少工厂时只支持普通类）：$e');
    }

    List<MethodMirror> constructors = classMirror.declarations.values
        .where((DeclarationMirror declaration) =>
            declaration is MethodMirror && declaration.isConstructor && !declaration.isStatic)
        .cast<MethodMirror>()
        .toList();

    MethodMirror target;
    for (MethodMirror constructor in constructors) {
      if (constructor.parameters.isEmpty && !constructor.isPrivate) {
        target = constructor;
        break;
      }
    }
    target ??= constructors.isEmpty ? null : constructors.first;

    if (target == null) {
      throw BeanCreationException(definition.name, '类型 $type 没有可用构造器');
    }
    if (target.parameters.isNotEmpty) {
      throw BeanCreationException(
          definition.name,
          '类型 $type 的构造器需要 ${target.parameters.length} 个参数；'
          '无工厂时只支持无参构造，请提供 factory 或改用组件扫描');
    }

    InstanceMirror instanceMirror =
        classMirror.newInstance(target.constructorName, const <dynamic>[], const <Symbol, dynamic>{});
    return instanceMirror.reflectee;
  }

  void _invokeInitMethod(BeanDefinition definition, dynamic instance) {
    String initMethod = definition.initMethod;
    if (initMethod == null || initMethod.isEmpty) {
      return;
    }
    MethodMirror method = _findMethod(instance.runtimeType, initMethod);
    if (method == null) {
      throw BeanCreationException(definition.name, '找不到初始化方法 "$initMethod"');
    }
    if (method.parameters.isNotEmpty) {
      throw BeanCreationException(definition.name, '初始化方法 "$initMethod" 必须无参');
    }
    reflect(instance).invoke(Symbol(initMethod), const <dynamic>[]);
  }

  MethodMirror _findMethod(Type type, String name) {
    ClassMirror classMirror;
    try {
      classMirror = reflectClass(type);
    } catch (e) {
      return null;
    }
    Symbol symbol = Symbol(name);
    MethodMirror method = classMirror.instanceMembers[symbol];
    if (method != null) {
      return method;
    }
    // 部分 VM 版本 instanceMembers 不含 getter 之外的自定义方法，这里再兜一次
    DeclarationMirror declaration = classMirror.declarations[symbol];
    if (declaration is MethodMirror) {
      return declaration;
    }
    return null;
  }

  /// 是否匹配（含子类/接口实现）
  bool _typeMatches(Type candidate, Type required) {
    if (candidate == null || required == null) {
      return false;
    }
    if (candidate == required) {
      return true;
    }
    try {
      return reflectClass(candidate).isSubtypeOf(reflectClass(required));
    } catch (e) {
      // 泛型实参、函数类型等无法 reflectClass 的情况按不匹配处理
      return false;
    }
  }

  bool _instanceMatches(dynamic instance, Type required) {
    if (required == null) {
      return true;
    }
    try {
      return reflect(instance).type.isSubtypeOf(reflectClass(required));
    } catch (e) {
      return instance.runtimeType == required;
    }
  }

  /// 关闭容器：按创建逆序调用 @PreDestroy
  void close() {
    if (_closed) {
      return;
    }
    _closed = true;
    List<String> order = List.from(_creationOrder.reversed);
    for (String name in order) {
      dynamic instance = _singletons[name];
      BeanDefinition definition = _definitions[name];
      if (instance == null || definition == null) {
        continue;
      }
      String destroyMethod = definition.destroyMethod;
      if (destroyMethod == null || destroyMethod.isEmpty) {
        continue;
      }
      try {
        reflect(instance).invoke(Symbol(destroyMethod), const <dynamic>[]);
        _destroyedOrder.add(name);
      } catch (e) {
        // 销毁失败不阻断其它 Bean 的销毁，但要让使用者看见
        print('Bean "$name" 销毁方法 "$destroyMethod" 执行失败：$e');
      }
    }
    _singletons.clear();
    _creationOrder.clear();
  }

  /// 已被销毁的 Bean 名称（测试/诊断用）
  List<String> get destroyedBeanNames => List.unmodifiable(_destroyedOrder);

  /// 由类型推导默认 Bean 名称：`UserServiceImpl` -> `userServiceImpl`
  static String defaultBeanName(Type type) {
    if (type == null) {
      return null;
    }
    String raw = type.toString();
    int generic = raw.indexOf('<');
    if (generic > 0) {
      raw = raw.substring(0, generic);
    }
    int dot = raw.lastIndexOf('.');
    if (dot >= 0) {
      raw = raw.substring(dot + 1);
    }
    if (raw.isEmpty) {
      return raw;
    }
    return raw.substring(0, 1).toLowerCase() + raw.substring(1);
  }
}