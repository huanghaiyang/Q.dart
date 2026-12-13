import 'package:Q/src/container/BeanDefinition.dart';
import 'package:Q/src/container/BeanScope.dart';
import 'package:Q/src/container/ComponentScanner.dart';
import 'package:Q/src/container/ContainerException.dart';
import 'package:Q/src/container/DefaultBeanContainer.dart';
import 'package:Q/src/container/PropertyResolver.dart';
import 'package:Q/src/container/ReflectiveBeanFactory.dart';
import 'package:test/test.dart';

import 'container_fixtures.dart';

/// 循环依赖测试用的两个类：A 依赖 B，B 依赖 A
class CycleA {
  final dynamic b;

  CycleA(this.b);
}

class CycleB {
  final dynamic a;

  CycleB(this.a);
}

/// 同类型两个候选，用来验证 primary / NoUniqueBean
class Channel {
  final String name;

  Channel(this.name);
}

/// 依赖注入容器单元测试。
void main() {
  group('注册与获取', () {
    test('注册现成实例后按名称与类型都能取到', () {
      DefaultBeanContainer container = DefaultBeanContainer();
      PrototypeTask instance = PrototypeTask();
      container.registerBeanInstance(instance, name: 'task');
      expect(identical(container.getBean('task'), instance), isTrue);
      expect(identical(container.getBean(PrototypeTask), instance), isTrue);
    });

    test('重名注册默认抛 BeanDefinitionException', () {
      DefaultBeanContainer container = DefaultBeanContainer();
      container.registerBeanInstance(Object(), name: 'dup');
      expect(() => container.registerBeanInstance(Object(), name: 'dup'),
          throwsA(isA<BeanDefinitionException>()));
    });

    test('allowOverride 为 true 时允许覆盖，且旧单例被清掉', () {
      DefaultBeanContainer container = DefaultBeanContainer(allowOverride: true);
      Object first = Object();
      Object second = Object();
      container.registerBeanInstance(first, name: 'dup');
      container.registerBeanInstance(second, name: 'dup');
      expect(identical(container.getBean('dup'), second), isTrue);
    });

    test('取不存在的 Bean 抛 NoSuchBeanException', () {
      DefaultBeanContainer container = DefaultBeanContainer();
      expect(() => container.getBean('missing'), throwsA(isA<NoSuchBeanException>()));
    });

    test('required: false 时取不存在返回 null', () {
      DefaultBeanContainer container = DefaultBeanContainer();
      expect(container.getBean('missing', required: false), isNull);
    });

    test('定义缺少名称时拒绝注册', () {
      DefaultBeanContainer container = DefaultBeanContainer();
      expect(() => container.registerDefinition(BeanDefinition(type: Object)),
          throwsA(isA<BeanDefinitionException>()));
    });
  });

  group('依赖解析与装配', () {
    test('构造器按类型注入，字段 @ConfigValue 读配置', () {
      DefaultBeanContainer container = DefaultBeanContainer(
        propertyResolver: MapPropertyResolver(<String, dynamic>{
          'app': <String, dynamic>{
            'user': <String, dynamic>{'prefix': 'u-'},
          },
        }),
      );
      container.registerDefinition(ComponentScanner().scanType(TestRepositoryImpl));
      container.registerDefinition(ComponentScanner().scanType(TestUserService));

      TestUserService service = container.getBean(TestUserService);
      expect(service.prefix, 'u-');
      expect(service.describe(7), 'u-item-7');
      // 注册即创建，@PostConstruct 已执行
      expect(service.initialized, isTrue);
    });

    test('配置缺失时使用注解里的默认值', () {
      DefaultBeanContainer container = DefaultBeanContainer(propertyResolver: MapPropertyResolver(<String, dynamic>{}));
      container.registerDefinition(ComponentScanner().scanType(TestRepositoryImpl));
      container.registerDefinition(ComponentScanner().scanType(TestUserService));

      TestUserService service = container.getBean(TestUserService);
      expect(service.prefix, 'user-');
    });

    test('字段按接口类型注入到实现类', () {
      DefaultBeanContainer container = DefaultBeanContainer(propertyResolver: MapPropertyResolver(<String, dynamic>{}));
      container.registerDefinition(ComponentScanner().scanType(TestRepositoryImpl));
      container.registerDefinition(ComponentScanner().scanType(TestUserService));

      BeanDefinition repositoryDefinition = container.getBeanDefinitions()
          .firstWhere((BeanDefinition definition) => definition.name == 'testRepository');
      expect(repositoryDefinition.type, TestRepository);
    });

    test('容器里的 Bean 可直接从类型接口取到', () {
      DefaultBeanContainer container = DefaultBeanContainer();
      container.registerDefinition(ComponentScanner().scanType(TestRepositoryImpl));
      dynamic repository = container.getBean(TestRepository);
      expect(repository.find(3), 'item-3');
    });

    test('原型作用域每次取都新建', () {
      PrototypeTask.created = 0;
      DefaultBeanContainer container = DefaultBeanContainer();
      BeanDefinition definition = ComponentScanner().scanType(PrototypeTask);
      container.registerDefinition(definition);

      dynamic first = container.getBean('prototypeTask');
      dynamic second = container.getBean('prototypeTask');
      expect(identical(first, second), isFalse);
      expect(PrototypeTask.created, 2);
    });

    test('单例作用域只创建一次', () {
      DefaultBeanContainer container = DefaultBeanContainer();
      container.registerDefinition(ComponentScanner().scanType(TestRepositoryImpl));
      dynamic first = container.getBean(TestRepository);
      dynamic second = container.getBean(TestRepository);
      expect(identical(first, second), isTrue);
    });

    test('同类型多候选时 primary 获胜', () {
      DefaultBeanContainer container = DefaultBeanContainer();
      Channel normal = Channel('normal');
      Channel primary = Channel('primary');
      container.registerBeanInstance(normal, name: 'normalChannel', type: Channel);
      container.registerBeanInstance(primary, name: 'primaryChannel', type: Channel, primary: true);
      expect(container.getBean(Channel).name, 'primary');
    });

    test('同类型多候选且无 primary 时抛 NoUniqueBeanException', () {
      DefaultBeanContainer container = DefaultBeanContainer();
      container.registerBeanInstance(Channel('a'), name: 'channelA', type: Channel);
      container.registerBeanInstance(Channel('b'), name: 'channelB', type: Channel);
      expect(() => container.getBean(Channel), throwsA(isA<NoUniqueBeanException>()));
    });

    test('按名称 + 类型组合获取可精确命中', () {
      DefaultBeanContainer container = DefaultBeanContainer();
      container.registerBeanInstance(Channel('a'), name: 'channelA', type: Channel);
      container.registerBeanInstance(Channel('b'), name: 'channelB', type: Channel);
      expect(container.getBeanByNameAndType('channelB', Channel).name, 'b');
      expect(container.getBeanByNameAndType('channelB', TestRepository, required: false), isNull);
    });

    test('循环依赖抛 CircularDependencyException 并带链路', () {
      DefaultBeanContainer container = DefaultBeanContainer();
      // 两个定义都懒加载：否则注册 A 时 B 还没注册，会先抛 NoSuchBean
      container.registerDefinition(BeanDefinitionBuilder()
          .withName('cycleA')
          .withType(CycleA)
          .withFactory((dynamic c) => CycleA(c.getBean('cycleB')))
          .lazyLoad()
          .build());
      container.registerDefinition(BeanDefinitionBuilder()
          .withName('cycleB')
          .withType(CycleB)
          .withFactory((dynamic c) => CycleB(c.getBean('cycleA')))
          .lazyLoad()
          .build());

      expect(() => container.getBean('cycleA'), throwsA(isA<CircularDependencyException>()));
    });

    test('工厂返回 null 视为创建失败', () {
      DefaultBeanContainer container = DefaultBeanContainer();
      expect(
        () => container.registerDefinition(
            BeanDefinitionBuilder().withName('bad').withType(Object).withFactory((dynamic c) => null).build()),
        throwsA(isA<BeanCreationException>()),
      );
    });

    test('无工厂且构造器需要参数时给出可操作错误', () {
      DefaultBeanContainer container = DefaultBeanContainer();
      expect(
        () => container.registerDefinition(
            BeanDefinitionBuilder().withName('badUser').withType(TestUserService).build()),
        throwsA(isA<BeanCreationException>()),
      );
    });
  });

  group('父子容器', () {
    test('子容器找不到时向父容器查', () {
      DefaultBeanContainer parent = DefaultBeanContainer();
      Channel shared = Channel('shared');
      parent.registerBeanInstance(shared, name: 'sharedChannel', type: Channel);

      DefaultBeanContainer child = DefaultBeanContainer(parent: parent);
      expect(identical(child.getBean(Channel), shared), isTrue);
      expect(child.containsType(Channel), isTrue);
    });

    test('子容器同名 Bean 优先于父容器', () {
      DefaultBeanContainer parent = DefaultBeanContainer();
      parent.registerBeanInstance(Channel('parent'), name: 'channel', type: Channel);

      DefaultBeanContainer child = DefaultBeanContainer(parent: parent);
      child.registerBeanInstance(Channel('child'), name: 'channel', type: Channel);
      expect(child.getBean(Channel).name, 'child');
    });
  });

  group('生命周期与查询', () {
    test('close 逆序执行 @PreDestroy', () {
      DefaultBeanContainer container = DefaultBeanContainer(propertyResolver: MapPropertyResolver(<String, dynamic>{}));
      container.registerDefinition(ComponentScanner().scanType(TestRepositoryImpl));
      container.registerDefinition(ComponentScanner().scanType(TestUserService));

      TestUserService service = container.getBean(TestUserService);
      expect(service.destroyed, isFalse);
      container.close();
      expect(service.destroyed, isTrue);
      expect(container.destroyedBeanNames, contains('testUserService'));
    });

    test('close 之后再取 Bean 抛容器异常', () {
      DefaultBeanContainer container = DefaultBeanContainer();
      container.registerBeanInstance(Object(), name: 'one');
      container.close();
      expect(() => container.getBean('one'), throwsA(isA<ContainerException>()));
    });

    test('getBeansOfType 按 order 升序返回全部候选', () {
      DefaultBeanContainer container = DefaultBeanContainer();
      container.registerBeanInstance(Channel('late'), name: 'late', type: Channel, order: 10);
      container.registerBeanInstance(Channel('early'), name: 'early', type: Channel, order: 1);
      List<dynamic> channels = container.getBeansOfType(Channel);
      expect(channels.map((dynamic item) => item.name).toList(), <String>['early', 'late']);
    });

    test('getBeanNames / getBeanDefinitions 覆盖已注册项', () {
      DefaultBeanContainer container = DefaultBeanContainer();
      container.registerBeanInstance(Object(), name: 'one');
      expect(container.getBeanNames(), contains('one'));
      expect(container.getBeanDefinitions().any((BeanDefinition definition) => definition.name == 'one'), isTrue);
      expect(container.containsBean('one'), isTrue);
    });
  });

  group('ReflectiveBeanFactory', () {
    test('缺少实现类型时抛 BeanCreationException', () {
      ReflectiveBeanFactory factory = ReflectiveBeanFactory(beanName: 'broken');
      expect(() => factory.create(DefaultBeanContainer()), throwsA(isA<BeanCreationException>()));
    });

    test('构造器依赖缺失时报出具体参数名', () {
      DefaultBeanContainer container = DefaultBeanContainer(propertyResolver: MapPropertyResolver(<String, dynamic>{}));
      ReflectiveBeanFactory factory =
          ReflectiveBeanFactory(implementationType: TestUserService, beanName: 'svc');
      expect(
        () => factory.create(container),
        throwsA(predicate((dynamic error) =>
            error is BeanCreationException && error.toString().contains('TestRepository'))),
      );
    });
  });
}