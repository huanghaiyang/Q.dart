import 'dart:mirrors';

import 'package:Q/src/container/BeanContainer.dart';
import 'package:Q/src/container/BeanDefinition.dart';
import 'package:Q/src/container/ContainerException.dart';
import 'package:Q/src/container/PropertyResolver.dart';
import 'package:Q/src/container/TypeConverter.dart';
import 'package:Q/src/container/annotation/Annotations.dart';

/// 反射工厂：按构造器 + 字段把 Bean 装配出来。
///
/// 装配顺序（与 Spring 的简化版一致）：
/// 1. 选构造器：带 `@Autowired` 的优先，否则唯一的非命名构造器；
/// 2. 逐个参数解析：`@Value` → 配置；`@Qualifier`/`@Autowired(限定符)` → 按名称；
///    其余按参数类型从容器取；
/// 3. 实例化后做字段注入：`@Autowired` 字段按类型/限定符、`@Value` 字段读配置；
/// 4. 初始化方法（`@PostConstruct`）由容器在创建完成后调用。
///
/// 参数上不允许写注解（Dart 的元数据只对声明有效）时，用 [valueHints] /
/// [autowiredHints] 显式指定 `参数名 -> 配置键 / 限定符` 作为兜底。
class ReflectiveBeanFactory {
  final Type implementationType;
  final String beanName;
  final Map<String, String> valueHints;
  final Map<String, String> autowiredHints;
  final PropertyResolver propertyResolver;

  ReflectiveBeanFactory({
    this.implementationType,
    this.beanName,
    this.valueHints,
    this.autowiredHints,
    this.propertyResolver,
  });

  /// 包装成 [BeanFactory]
  BeanFactory asFactory() {
    return (BeanContainer container) {
      PropertyResolver resolver = propertyResolver;
      if (resolver == null && container != null) {
        resolver = container.propertyResolver;
      }
      return create(container, propertyResolver: resolver);
    };
  }

  dynamic create(BeanContainer container, {PropertyResolver propertyResolver}) {
    if (implementationType == null) {
      throw BeanCreationException(beanName ?? 'unknown', '缺少实现类型，无法反射创建');
    }
    PropertyResolver resolver = propertyResolver ?? this.propertyResolver;

    ClassMirror classMirror;
    try {
      classMirror = reflectClass(implementationType);
    } catch (e) {
      throw BeanCreationException(beanName ?? implementationType.toString(), '类不可反射：$e');
    }

    MethodMirror constructor = _selectConstructor(classMirror);
    if (constructor == null) {
      throw BeanCreationException(beanName ?? implementationType.toString(), '没有可用构造器');
    }

    List<dynamic> positional = <dynamic>[];
    Map<Symbol, dynamic> named = <Symbol, dynamic>{};
    for (ParameterMirror parameter in constructor.parameters) {
      dynamic argument = _resolveParameter(parameter, container, resolver);
      if (parameter.isNamed) {
        named[parameter.simpleName] = argument;
      } else {
        positional.add(argument);
      }
    }

    dynamic instance;
    try {
      // 注意：构造器只能用 ClassMirror.newInstance(constructorName, ...) 调用，
      // MethodMirror 上没有 newInstance
      InstanceMirror instanceMirror = classMirror.newInstance(constructor.constructorName, positional, named);
      instance = instanceMirror.reflectee;
    } catch (e) {
      throw BeanCreationException(beanName ?? implementationType.toString(), '构造器执行失败：$e');
    }

    _injectFields(classMirror, instance, container, resolver);
    return instance;
  }

  MethodMirror _selectConstructor(ClassMirror classMirror) {
    List<MethodMirror> constructors = <MethodMirror>[];
    for (DeclarationMirror declaration in classMirror.declarations.values) {
      if (declaration is MethodMirror && declaration.isConstructor && !declaration.isStatic) {
        constructors.add(declaration);
      }
    }
    if (constructors.isEmpty) {
      return null;
    }
    for (MethodMirror constructor in constructors) {
      if (_hasAnnotation(constructor.metadata, Autowired)) {
        return constructor;
      }
    }
    List<MethodMirror> publicConstructors =
        constructors.where((MethodMirror constructor) => !constructor.isPrivate).toList();
    if (publicConstructors.length == 1) {
      return publicConstructors.single;
    }
    for (MethodMirror constructor in publicConstructors) {
      if (constructor.parameters.isEmpty) {
        return constructor;
      }
    }
    return publicConstructors.isEmpty ? constructors.first : publicConstructors.first;
  }

  dynamic _resolveParameter(ParameterMirror parameter, BeanContainer container, PropertyResolver resolver) {
    String parameterName = _symbolName(parameter.simpleName);
    String valueKey = _valueKeyOf(parameter.metadata);
    if (valueKey == null && valueHints != null) {
      valueKey = valueHints[parameterName];
    }
    if (valueKey != null) {
      return _resolveValue(valueKey, _parameterType(parameter), resolver, '参数 $parameterName');
    }

    String qualifier = _qualifierOf(parameter.metadata);
    if (qualifier == null && autowiredHints != null) {
      qualifier = autowiredHints[parameterName];
    }

    Type type = _parameterType(parameter);
    if (type == null) {
      throw BeanCreationException(beanName ?? 'unknown',
          '参数 "$parameterName" 既没有 @Value 也没有可解析的类型，无法注入');
    }
    if (qualifier != null) {
      return _getByQualifier(container, qualifier, type, parameterName);
    }
    dynamic bean = container.getBean(type, required: false);
    if (bean == null) {
      if (parameter.isOptional) {
        return null;
      }
      throw BeanCreationException(beanName ?? 'unknown',
          '参数 "$parameterName" 需要类型 $type 的 Bean，但容器里没有');
    }
    return bean;
  }

  void _injectFields(ClassMirror classMirror, dynamic instance, BeanContainer container, PropertyResolver resolver) {
    InstanceMirror instanceMirror = reflect(instance);
    classMirror.declarations.forEach((Symbol symbol, DeclarationMirror declaration) {
      if (declaration is! VariableMirror) {
        return;
      }
      VariableMirror field = declaration;
      if (field.isStatic) {
        return;
      }
      String fieldName = _symbolName(symbol);
      String valueKey = _valueKeyOf(field.metadata);
      if (valueKey == null && valueHints != null) {
        valueKey = valueHints[fieldName];
      }
      if (valueKey != null) {
        dynamic value = _resolveValue(valueKey, _declaredType(field), resolver, '字段 $fieldName');
        instanceMirror.setField(symbol, value);
        return;
      }

      String qualifier = _qualifierOf(field.metadata);
      if (qualifier == null && autowiredHints != null) {
        qualifier = autowiredHints[fieldName];
      }
      bool autowired = _hasAnnotation(field.metadata, Autowired);
      if (!autowired && qualifier == null) {
        return;
      }
      Type type = _declaredType(field);
      dynamic value = qualifier != null
          ? _getByQualifier(container, qualifier, type, '字段 $fieldName')
          : container.getBean(type);
      instanceMirror.setField(symbol, value);
    });
  }

  dynamic _getByQualifier(BeanContainer container, String qualifier, Type type, String where) {
    dynamic byName = container.getBeanByNameAndType(qualifier, type, required: false);
    if (byName != null) {
      return byName;
    }
    // 名称没命中时，扫描带该限定符的定义
    List<dynamic> candidates = <dynamic>[];
    for (BeanDefinition definition in container.getBeanDefinitions()) {
      if (definition.hasQualifier(qualifier)) {
        candidates.add(container.getBean(definition.name));
      }
    }
    if (candidates.length == 1) {
      return candidates.single;
    }
    if (candidates.isEmpty) {
      throw BeanCreationException(beanName ?? where, '找不到限定符 "$qualifier" 对应的 Bean（$where）');
    }
    throw BeanCreationException(beanName ?? where, '限定符 "$qualifier" 匹配到多个 Bean（$where）');
  }

  dynamic _resolveValue(String key, Type targetType, PropertyResolver resolver, String where) {
    PropertyResolver actual = resolver;
    if (actual == null) {
      throw BeanCreationException(beanName ?? where, '@ConfigValue("$key") 需要 PropertyResolver，但容器没有配置');
    }
    String propertyKey = key;
    String defaultValue;
    int separator = key.indexOf(':');
    if (separator > 0) {
      propertyKey = key.substring(0, separator);
      defaultValue = key.substring(separator + 1);
    }

    dynamic raw = actual.getProperty(propertyKey);
    if (raw == null) {
      if (defaultValue != null) {
        raw = defaultValue;
      } else {
        throw BeanCreationException(beanName ?? where, '配置项 "$propertyKey" 不存在且没有默认值（$where）');
      }
    }

    if (targetType == null) {
      // 目标声明为 dynamic：原样返回，由使用方自己转
      return raw;
    }
    return TypeConverter.convert(raw, targetType, hint: '$where <- $propertyKey');
  }

  Type _declaredType(VariableMirror field) {
    try {
      return field.type.reflectedType;
    } catch (e) {
      return null;
    }
  }

  Type _parameterType(ParameterMirror parameter) {
    try {
      Type type = parameter.type.reflectedType;
      if (type == dynamic || type == Object) {
        return null;
      }
      return type;
    } catch (e) {
      return null;
    }
  }

  String _valueKeyOf(List<InstanceMirror> metadata) {
    for (InstanceMirror item in metadata) {
      if (item.reflectee is ConfigValue) {
        return (item.reflectee as ConfigValue).key;
      }
    }
    return null;
  }

  String _qualifierOf(List<InstanceMirror> metadata) {
    for (InstanceMirror item in metadata) {
      if (item.reflectee is Qualifier) {
        return (item.reflectee as Qualifier).value;
      }
      if (item.reflectee is Autowired) {
        String qualifier = (item.reflectee as Autowired).qualifier;
        if (qualifier != null && qualifier.isNotEmpty) {
          return qualifier;
        }
      }
    }
    return null;
  }

  bool _hasAnnotation(List<InstanceMirror> metadata, Type annotationType) {
    for (InstanceMirror item in metadata) {
      if (item.reflectee.runtimeType == annotationType) {
        return true;
      }
    }
    return false;
  }

  String _symbolName(Symbol symbol) {
    String raw = symbol.toString();
    if (raw.startsWith('Symbol("') && raw.endsWith('")')) {
      return raw.substring(8, raw.length - 2);
    }
    if (raw.startsWith('#')) {
      return raw.substring(1);
    }
    return raw;
  }
}
