import 'dart:mirrors';

import 'package:Q/src/container/BeanDefinition.dart';
import 'package:Q/src/container/BeanScope.dart';
import 'package:Q/src/container/ComponentScanner.dart';
import 'package:Q/src/container/ContainerException.dart';
import 'package:Q/src/container/DefaultBeanContainer.dart';
import 'package:Q/src/container/PropertyResolver.dart';
import 'package:Q/src/event/ApplicationEvent.dart';
import 'package:Q/src/event/EventBus.dart';
import 'package:Q/src/module/ModuleDefinition.dart';
import 'package:Q/src/module/ModuleRegistry.dart';

import 'container_fixtures.dart';

/// 架构层运行时验证：容器、组件扫描、事件总线、模块系统。
///
/// 运行：dart test/container_verify.dart
///
/// 与单测的区别：这里串起来跑一条完整启动链路
/// （扫描 → 注册 → 装配 → 注入 → 事件 → 模块启停 → 销毁），
/// 用于确认各层接口在真实调用顺序下没有裂缝。
void main() {
  int failed = 0;
  void check(String name, bool ok, [dynamic detail]) {
    print('${ok ? "PASS" : "FAIL"}  $name${detail == null ? "" : "  -> $detail"}');
    if (!ok) failed++;
  }

  // 1. 组件扫描
  ComponentScanner scanner = ComponentScanner();
  BeanDefinition userServiceDefinition = scanner.scanType(TestUserService);
  check('scan @Service', userServiceDefinition != null && userServiceDefinition.name == 'testUserService');
  check('scan lifecycle', userServiceDefinition.initMethod == 'init' && userServiceDefinition.destroyMethod == 'dispose');
  check('scan non-component', scanner.scanType(NotAComponent) == null);

  // 2. 容器装配
  DefaultBeanContainer container = DefaultBeanContainer(
    propertyResolver: MapPropertyResolver(<String, dynamic>{
      'app': <String, dynamic>{
        'user': <String, dynamic>{'prefix': 'v-'},
      },
    }),
  );
  container.registerDefinition(scanner.scanType(TestRepositoryImpl));
  container.registerDefinition(userServiceDefinition);

  TestUserService service = container.getBean(TestUserService);
  check('constructor injection', service.describe(9) == 'v-item-9', service.describe(9));
  check('@PostConstruct ran', service.initialized == true);

  // 3. 原型作用域
  PrototypeTask.created = 0;
  container.registerDefinition(scanner.scanType(PrototypeTask));
  dynamic task1 = container.getBean('prototypeTask');
  dynamic task2 = container.getBean('prototypeTask');
  check('prototype creates new instance', !identical(task1, task2));
  check('prototype not eagerly created on register', PrototypeTask.created == 2, PrototypeTask.created);

  // 4. 事件总线
  EventBus bus = EventBus();
  int pingCount = 0;
  bus.subscribe(PingEvent, (ApplicationEvent event) {
    pingCount++;
  });
  bus.publish(PingEvent('x'));
  check('event published', pingCount == 1);

  EventSubscription once = bus.subscribeOnce(PingEvent, (ApplicationEvent event) {});
  bus.publish(PingEvent('y'));
  once.cancel();
  check('subscribeOnce fires once', pingCount == 2);

  // 5. 模块系统
  List<String> lifecycle = <String>[];
  ModuleRegistry registry = ModuleRegistry(container: container, scanner: scanner, eventBus: bus);
  registry.register(ModuleDefinition(
    name: 'data',
    onStart: () => lifecycle.add('start:data'),
    onStop: () => lifecycle.add('stop:data'),
  ));
  registry.register(ModuleDefinition(
    name: 'web',
    requires: <String>['data'],
    components: <Type>[PrimaryNotifier],
    onStart: () => lifecycle.add('start:web'),
    onStop: () => lifecycle.add('stop:web'),
  ));
  List<String> order = registry.startAll();
  check('module start order', order.length == 2 && order[0] == 'data', order);
  check('module registered component', container.containsBean('primaryNotifier'));
  registry.stopAll();
  check('module stop reverse',
      lifecycle.join(",") == 'start:data,start:web,stop:web,stop:data', lifecycle.join(","));

  // 6. 异常路径
  bool circularCaught = false;
  try {
    DefaultBeanContainer bad = DefaultBeanContainer();
    bad.registerDefinition(BeanDefinitionBuilder()
        .withName('a')
        .withType(CycleA)
        .withFactory((dynamic c) => CycleA(c.getBean('b')))
        .lazyLoad()
        .build());
    bad.registerDefinition(BeanDefinitionBuilder()
        .withName('b')
        .withType(CycleB)
        .withFactory((dynamic c) => CycleB(c.getBean('a')))
        .lazyLoad()
        .build());
    bad.getBean('a');
  } on CircularDependencyException {
    circularCaught = true;
  }
  check('circular dependency detected', circularCaught);

  bool missingCaught = false;
  try {
    container.getBean('notRegistered');
  } on NoSuchBeanException {
    missingCaught = true;
  }
  check('missing bean throws', missingCaught);

  // 7. 关闭：@PreDestroy
  container.close();
  check('@PreDestroy ran', service.destroyed == true);
  check('container closed', container.singletonNames.isEmpty);

  // 8. 扫描库
  LibraryMirror library = reflectClass(TestUserService).owner;
  List<BeanDefinition> libraryDefinitions = scanner.scanLibrary(library);
  check('scan library', libraryDefinitions.length >= 3, libraryDefinitions.length);

  print(failed == 0 ? '\nALL PASSED' : '\n$failed CHECK(S) FAILED');
}

class PingEvent extends ApplicationEvent {
  final String message;

  PingEvent(this.message) : super();
}

class CycleA {
  final dynamic b;

  CycleA(this.b);
}

class CycleB {
  final dynamic a;

  CycleB(this.a);
}