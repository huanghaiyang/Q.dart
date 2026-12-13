import 'dart:mirrors';

import 'package:Q/src/container/ComponentScanner.dart';
import 'package:Q/src/container/DefaultBeanContainer.dart';
import 'package:Q/src/container/PropertyResolver.dart';
import 'package:Q/src/event/ApplicationEvent.dart';
import 'package:Q/src/event/EventBus.dart';
import 'package:Q/src/module/ModuleDefinition.dart';
import 'package:Q/src/module/ModuleRegistry.dart';
import 'package:test/test.dart';

import 'container_fixtures.dart';

/// 模块系统单元测试：依赖拓扑、启动/停止顺序、失败回滚。
void main() {
  DefaultBeanContainer newContainer() =>
      DefaultBeanContainer(propertyResolver: MapPropertyResolver(<String, dynamic>{}));

  group('依赖排序', () {
    test('依赖模块排在前面', () {
      ModuleRegistry registry = ModuleRegistry(container: newContainer());
      registry.register(ModuleDefinition(name: 'web', requires: <String>['service']));
      registry.register(ModuleDefinition(name: 'service', requires: <String>['data']));
      registry.register(ModuleDefinition(name: 'data'));

      expect(registry.resolveOrder(), <String>['data', 'service', 'web']);
    });

    test('依赖成环时抛 ModuleException 并带链路', () {
      ModuleRegistry registry = ModuleRegistry(container: newContainer());
      registry.register(ModuleDefinition(name: 'a', requires: <String>['b']));
      registry.register(ModuleDefinition(name: 'b', requires: <String>['a']));
      expect(() => registry.resolveOrder(), throwsA(isA<ModuleException>()));
    });

    test('依赖未注册时抛 ModuleException', () {
      ModuleRegistry registry = ModuleRegistry(container: newContainer());
      registry.register(ModuleDefinition(name: 'web', requires: <String>['ghost']));
      expect(() => registry.resolveOrder(), throwsA(isA<ModuleException>()));
    });

    test('重名模块拒绝注册', () {
      ModuleRegistry registry = ModuleRegistry(container: newContainer());
      registry.register(ModuleDefinition(name: 'a'));
      expect(() => registry.register(ModuleDefinition(name: 'a')), throwsA(isA<ModuleException>()));
    });
  });

  group('启动与停止', () {
    test('按依赖顺序启动，逆序停止', () {
      List<String> events = <String>[];
      ModuleRegistry registry = ModuleRegistry(container: newContainer());
      registry.register(ModuleDefinition(
        name: 'data',
        onStart: () => events.add('start:data'),
        onStop: () => events.add('stop:data'),
      ));
      registry.register(ModuleDefinition(
        name: 'service',
        requires: <String>['data'],
        onStart: () => events.add('start:service'),
        onStop: () => events.add('stop:service'),
      ));

      List<String> started = registry.startAll();
      expect(started, <String>['data', 'service']);
      registry.stopAll();
      expect(events, <String>['start:data', 'start:service', 'stop:service', 'stop:data']);
      expect(registry.startedModules, isEmpty);
    });

    test('条件装配为 false 的模块被跳过', () {
      ModuleRegistry registry = ModuleRegistry(container: newContainer());
      bool started = false;
      registry.register(ModuleDefinition(
        name: 'optional',
        condition: () => false,
        onStart: () => started = true,
      ));
      registry.startAll();
      expect(started, isFalse);
      expect(registry.getModule('optional').state, ModuleState.DISABLED);
    });

    test('模块启动失败时回滚已启动模块', () {
      List<String> events = <String>[];
      ModuleRegistry registry = ModuleRegistry(container: newContainer());
      registry.register(ModuleDefinition(
        name: 'first',
        onStart: () => events.add('start:first'),
        onStop: () => events.add('stop:first'),
      ));
      registry.register(ModuleDefinition(
        name: 'broken',
        requires: <String>['first'],
        onStart: () {
          throw StateError('boom');
        },
      ));

      expect(() => registry.startAll(), throwsA(isA<ModuleException>()));
      expect(events, <String>['start:first', 'stop:first']);
      expect(registry.getModule('broken').state, ModuleState.FAILED);
    });

    test('重复启动同一模块不重复执行钩子', () {
      int starts = 0;
      ModuleRegistry registry = ModuleRegistry(container: newContainer());
      ModuleDefinition module = ModuleDefinition(name: 'once', onStart: () => starts++);
      registry.register(module);
      registry.startModule(module);
      registry.startModule(module);
      expect(starts, 1);
    });
  });

  group('组件装配', () {
    test('启动模块时把组件注册进容器', () {
      DefaultBeanContainer container = newContainer();
      ModuleRegistry registry = ModuleRegistry(container: container, scanner: ComponentScanner());
      registry.register(ModuleDefinition(name: 'fixtures', components: <Type>[TestRepositoryImpl, TestUserService]));
      registry.startAll();

      expect(container.containsBean('testRepository'), isTrue);
      expect(container.containsBean('testUserService'), isTrue);
      expect(container.getBean(TestRepository).find(1), 'item-1');
    });

    test('扫描库的模块同样能装配', () {
      DefaultBeanContainer container = newContainer();
      ModuleRegistry registry = ModuleRegistry(container: container, scanner: ComponentScanner());
      registry.register(ModuleDefinition(
        name: 'library',
        libraries: <LibraryMirror>[reflectClass(TestUserService).owner],
      ));
      registry.startAll();
      expect(container.containsBean('testUserService'), isTrue);
    });

    test('同名组件不会被后来的模块覆盖', () {
      DefaultBeanContainer container = newContainer();
      ModuleRegistry registry = ModuleRegistry(container: container, scanner: ComponentScanner());
      registry.register(ModuleDefinition(name: 'one', components: <Type>[TestRepositoryImpl]));
      registry.register(ModuleDefinition(name: 'two', components: <Type>[TestRepositoryImpl]));
      registry.startAll();
      expect(container.getBeanNames().where((String name) => name == 'testRepository').length, 1);
    });

    test('模块生命周期事件发到事件总线', () {
      EventBus bus = EventBus();
      List<String> phases = <String>[];
      bus.subscribe(ModuleLifecycleEvent, (ApplicationEvent event) {
        phases.add((event as ModuleLifecycleEvent).phase);
      });
      ModuleRegistry registry = ModuleRegistry(container: newContainer(), eventBus: bus);
      registry.register(ModuleDefinition(name: 'a'));
      registry.startAll();
      registry.stopAll();
      expect(phases, <String>['ModuleStartedEvent', 'ModuleStoppedEvent']);
    });
  });
}