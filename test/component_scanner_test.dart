import 'dart:mirrors';

import 'package:Q/src/container/BeanDefinition.dart';
import 'package:Q/src/container/BeanScope.dart';
import 'package:Q/src/container/ComponentScanner.dart';
import 'package:test/test.dart';

import 'container_fixtures.dart';

/// 组件扫描单元测试：注解 → BeanDefinition 的翻译是否正确。
void main() {
  group('ComponentScanner.scanType', () {
    test('@Service 未指定名称时按类名首字母小写', () {
      BeanDefinition definition = ComponentScanner().scanType(TestUserService);
      expect(definition, isNotNull);
      expect(definition.name, 'testUserService');
      expect(definition.implementationType, TestUserService);
    });

    test('只实现一个接口时，对外类型暴露接口', () {
      BeanDefinition definition = ComponentScanner().scanType(TestRepositoryImpl);
      expect(definition.name, 'testRepository');
      expect(definition.type, TestRepository);
      expect(definition.implementationType, TestRepositoryImpl);
    });

    test('@PostConstruct / @PreDestroy 被识别成生命周期方法', () {
      BeanDefinition definition = ComponentScanner().scanType(TestUserService);
      expect(definition.initMethod, 'init');
      expect(definition.destroyMethod, 'dispose');
    });

    test('@BeanComponentScope 控制作用域', () {
      BeanDefinition definition = ComponentScanner().scanType(PrototypeTask);
      expect(definition.scope, BeanScope.PROTOTYPE);
      expect(definition.isSingleton, isFalse);
    });

    test('@Primary / @Order 被带到定义上', () {
      BeanDefinition definition = ComponentScanner().scanType(PrimaryNotifier);
      expect(definition.primary, isTrue);
      expect(definition.order, 5);
    });

    test('没有组件注解的类返回 null', () {
      expect(ComponentScanner().scanType(NotAComponent), isNull);
    });

    test('显式名称覆盖类名推导', () {
      BeanDefinition definition = ComponentScanner().scanType(TestUserService, name: 'customUserService');
      expect(definition.name, 'customUserService');
    });

    test('定义自带工厂，且限定符包含自身名称', () {
      BeanDefinition definition = ComponentScanner().scanType(TestUserService);
      expect(definition.hasFactory, isTrue);
      expect(definition.hasQualifier('testUserService'), isTrue);
      expect(definition.source, contains('ComponentScanner'));
    });
  });

  group('ComponentScanner.scanLibrary', () {
    test('扫描整个库能找到本文件里的组件', () {
      LibraryMirror library = reflectClass(TestUserService).owner;
      List<BeanDefinition> definitions = ComponentScanner().scanLibrary(library);
      List<String> names = definitions.map((BeanDefinition definition) => definition.name).toList();

      expect(names, contains('testUserService'));
      expect(names, contains('testRepository'));
      expect(names, contains('prototypeTask'));
      // 非组件不能混进来
      expect(names, isNot(contains('notAComponent')));
    });

    test('结果按名称排序，启动顺序稳定', () {
      LibraryMirror library = reflectClass(TestUserService).owner;
      List<BeanDefinition> definitions = ComponentScanner().scanLibrary(library);
      List<String> names = definitions.map((BeanDefinition definition) => definition.name).toList();
      List<String> sorted = List.from(names)..sort();
      expect(names, sorted);
    });
  });
}