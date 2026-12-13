import 'dart:mirrors';

import 'package:Q/src/annotation/Controller.dart';
import 'package:Q/src/container/BeanDefinition.dart';
import 'package:Q/src/container/BeanScope.dart';
import 'package:Q/src/container/ReflectiveBeanFactory.dart';
import 'package:Q/src/container/annotation/Annotations.dart';

/// 组件扫描：把带 `@Component` / `@Service` / `@Repository` / `@Controller`
/// 的类翻译成 [BeanDefinition]。
///
/// 只做「发现 + 描述」，不创建实例——创建与缓存是容器的事。
/// 这样扫描结果可以先被过滤、排序、加装饰，再统一注册。
class ComponentScanner {
  /// 扫描一个库，返回其中的组件定义（按名称排序，保证启动顺序稳定）
  List<BeanDefinition> scanLibrary(LibraryMirror library) {
    List<BeanDefinition> definitions = <BeanDefinition>[];
    if (library == null) {
      return definitions;
    }
    library.declarations.forEach((Symbol symbol, DeclarationMirror declaration) {
      if (declaration is! ClassMirror) {
        return;
      }
      BeanDefinition definition = describeClass(declaration);
      if (definition != null) {
        definitions.add(definition);
      }
    });
    definitions.sort((BeanDefinition a, BeanDefinition b) => a.name.compareTo(b.name));
    return definitions;
  }

  /// 扫描多个库
  List<BeanDefinition> scanLibraries(List<LibraryMirror> libraries) {
    List<BeanDefinition> definitions = <BeanDefinition>[];
    if (libraries == null) {
      return definitions;
    }
    for (LibraryMirror library in libraries) {
      definitions.addAll(scanLibrary(library));
    }
    definitions.sort((BeanDefinition a, BeanDefinition b) => a.name.compareTo(b.name));
    return definitions;
  }

  /// 显式指定类型扫描（不依赖库遍历，适合测试与按需注册）
  BeanDefinition scanType(Type type, {String name}) {
    ClassMirror classMirror;
    try {
      classMirror = reflectClass(type);
    } catch (e) {
      return null;
    }
    return describeClass(classMirror, name: name);
  }

  /// 把一个类翻译成定义；不是组件就返回 null
  BeanDefinition describeClass(ClassMirror classMirror, {String name}) {
    if (classMirror == null) {
      return null;
    }
    if (classMirror.isAbstract == true) {
      // 抽象类不能直接实例化；接口更不该被当成组件
      return null;
    }

    List<InstanceMirror> metadata = classMirror.metadata;
    if (_has(metadata, IgnoreComponent)) {
      return null;
    }

    String declaredName = name ?? _componentName(metadata);
    if (declaredName == null && !_isComponent(metadata)) {
      return null;
    }

    Type implementationType;
    try {
      implementationType = classMirror.reflectedType;
    } catch (e) {
      return null;
    }

    Type exposedType = _exposedType(classMirror, implementationType);
    String beanName = declaredName ?? _defaultBeanName(implementationType);
    BeanScope scope = _scopeOf(metadata);
    bool primary = _has(metadata, Primary);
    int order = _orderOf(metadata);
    String initMethod = _lifecycleMethod(classMirror, PostConstruct);
    String destroyMethod = _lifecycleMethod(classMirror, PreDestroy);

    ReflectiveBeanFactory factory = ReflectiveBeanFactory(
      implementationType: implementationType,
      beanName: beanName,
    );

    return BeanDefinitionBuilder()
        .withName(beanName)
        .withType(exposedType)
        .withImplementationType(implementationType)
        .withFactory(factory.asFactory())
        .withScope(scope)
        .withPrimaryFlag(primary)
        .withOrder(order)
        .withInitMethod(initMethod)
        .withDestroyMethod(destroyMethod)
        .withQualifiers(<String>[beanName])
        .from('ComponentScanner(${classMirror.simpleName})')
        .build();
  }

  /// 若类只实现了一个接口、且父类是 Object，就把接口作为对外类型。
  /// 这样 `getBean(UserRepository)` 能命中 `UserRepositoryImpl`。
  Type _exposedType(ClassMirror classMirror, Type fallback) {
    try {
      List<ClassMirror> interfaces = classMirror.superinterfaces;
      ClassMirror superclass = classMirror.superclass;
      bool extendsOnlyObject = superclass == null || superclass.simpleName == const Symbol('Object') ||
          superclass.simpleName.toString() == 'Symbol("Object")';
      if (interfaces.length == 1 && extendsOnlyObject) {
        Type interfaceType = interfaces.single.reflectedType;
        if (interfaceType != null) {
          return interfaceType;
        }
      }
    } catch (e) {
      // 泛型接口等无法取 reflectedType 时退回实现类
    }
    return fallback;
  }

  bool _isComponent(List<InstanceMirror> metadata) {
    return _has(metadata, Component) ||
        _has(metadata, Service) ||
        _has(metadata, Repository) ||
        _has(metadata, Controller);
  }

  /// 注解上的自定义名称
  String _componentName(List<InstanceMirror> metadata) {
    for (InstanceMirror item in metadata) {
      dynamic value = item.reflectee;
      String name;
      if (value is Component) {
        name = value.value;
      } else if (value is Service) {
        name = value.value;
      } else if (value is Repository) {
        name = value.value;
      } else if (value is Controller) {
        name = value.value;
      }
      if (name != null && name.isNotEmpty) {
        return name;
      }
    }
    return null;
  }

  BeanScope _scopeOf(List<InstanceMirror> metadata) {
    for (InstanceMirror item in metadata) {
      if (item.reflectee is BeanComponentScope) {
        return (item.reflectee as BeanComponentScope).value;
      }
    }
    return BeanScope.SINGLETON;
  }

  int _orderOf(List<InstanceMirror> metadata) {
    for (InstanceMirror item in metadata) {
      if (item.reflectee is Order) {
        return (item.reflectee as Order).value;
      }
    }
    return 0;
  }

  /// 找带指定生命周期注解的无参方法
  String _lifecycleMethod(ClassMirror classMirror, Type annotationType) {
    String found;
    classMirror.declarations.forEach((Symbol symbol, DeclarationMirror declaration) {
      if (found != null) {
        return;
      }
      if (declaration is! MethodMirror) {
        return;
      }
      MethodMirror method = declaration;
      if (method.isConstructor || method.isStatic) {
        return;
      }
      if (method.parameters.isNotEmpty) {
        return;
      }
      if (_has(method.metadata, annotationType)) {
        found = _symbolName(symbol);
      }
    });
    return found;
  }

  bool _has(List<InstanceMirror> metadata, Type annotationType) {
    if (metadata == null) {
      return false;
    }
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

  String _defaultBeanName(Type type) {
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