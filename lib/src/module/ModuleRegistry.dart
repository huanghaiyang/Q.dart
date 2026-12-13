import 'package:Q/src/container/BeanDefinition.dart';
import 'package:Q/src/container/ComponentScanner.dart';
import 'package:Q/src/container/DefaultBeanContainer.dart';
import 'package:Q/src/event/ApplicationEvent.dart';
import 'package:Q/src/event/EventBus.dart';
import 'package:Q/src/module/ModuleDefinition.dart';

/// 模块注册表：按依赖顺序启动模块、逆序停止。
///
/// 每个模块启动时把它的组件定义注册进容器；依赖拓扑由 [requires]
/// 决定，出现环直接失败（而不是启动到一半才发现）。
class ModuleRegistry {
  final DefaultBeanContainer container;
  final ComponentScanner scanner;
  final EventBus eventBus;

  final Map<String, ModuleDefinition> _modules = <String, ModuleDefinition>{};
  final List<String> _startOrder = <String>[];

  ModuleRegistry({
    this.container,
    this.scanner,
    this.eventBus,
  });

  /// 已注册模块名（注册顺序）
  List<String> get moduleNames => List.unmodifiable(_modules.keys.toList());

  /// 已成功启动的模块名（启动顺序）
  List<String> get startedModules => List.unmodifiable(_startOrder);

  ModuleDefinition getModule(String name) {
    return _modules[name];
  }

  /// 注册模块；重名直接抛错
  void register(ModuleDefinition module) {
    if (module == null || module.name == null || module.name.isEmpty) {
      throw ModuleException('模块缺少名称');
    }
    if (_modules.containsKey(module.name)) {
      throw ModuleException('模块 "${module.name}" 已注册');
    }
    _modules[module.name] = module;
  }

  /// 按依赖顺序启动全部（或指定的）模块。
  ///
  /// 任何模块启动失败都会把已启动的模块逆序停止，避免半启动状态。
  List<String> startAll() {
    List<String> order = resolveOrder();
    List<String> started = <String>[];
    try {
      for (String name in order) {
        ModuleDefinition module = _modules[name];
        if (!module.isEnabled()) {
          module.state = ModuleState.DISABLED;
          continue;
        }
        startModule(module);
        started.add(name);
      }
    } catch (e) {
      for (String name in started.reversed) {
        try {
          stopModule(_modules[name]);
        } catch (ignored) {
          // 回滚阶段不再抛错，保留原始失败原因
        }
      }
      rethrow;
    }
    return started;
  }

  /// 启动单个模块（不检查依赖是否已启动，由调用方保证）
  void startModule(ModuleDefinition module) {
    if (module.state == ModuleState.STARTED) {
      return;
    }
    module.state = ModuleState.STARTING;
    try {
      _registerComponents(module);
      if (module.onStart != null) {
        module.onStart();
      }
      module.state = ModuleState.STARTED;
      if (!_startOrder.contains(module.name)) {
        _startOrder.add(module.name);
      }
      _publish('ModuleStartedEvent', module.name);
    } catch (e) {
      module.state = ModuleState.FAILED;
      throw ModuleException('模块 "${module.name}" 启动失败：$e');
    }
  }

  /// 停止全部已启动模块（逆序）
  void stopAll() {
    List<String> order = List.from(_startOrder.reversed);
    for (String name in order) {
      ModuleDefinition module = _modules[name];
      if (module == null) {
        continue;
      }
      try {
        stopModule(module);
      } catch (e) {
        print('模块 "$name" 停止失败：$e');
      }
    }
    _startOrder.clear();
  }

  void stopModule(ModuleDefinition module) {
    if (module.state != ModuleState.STARTED) {
      return;
    }
    module.state = ModuleState.STOPPING;
    try {
      if (module.onStop != null) {
        module.onStop();
      }
      module.state = ModuleState.STOPPED;
      _startOrder.remove(module.name);
      _publish('ModuleStoppedEvent', module.name);
    } catch (e) {
      module.state = ModuleState.FAILED;
      throw ModuleException('模块 "${module.name}" 停止失败：$e');
    }
  }

  /// 计算启动顺序（依赖在前）；有环或依赖缺失时抛错
  List<String> resolveOrder() {
    List<String> order = <String>[];
    Map<String, int> marks = <String, int>{}; // 1=访问中 2=完成
    List<String> stack = <String>[];

    void visit(String name) {
      int mark = marks[name] ?? 0;
      if (mark == 2) {
        return;
      }
      if (mark == 1) {
        List<String> chain = List.from(stack);
        chain.add(name);
        throw ModuleException('模块依赖存在环', chain: chain);
      }
      ModuleDefinition module = _modules[name];
      if (module == null) {
        List<String> chain = List.from(stack);
        chain.add(name);
        throw ModuleException('依赖的模块 "$name" 未注册', chain: chain);
      }
      marks[name] = 1;
      stack.add(name);
      for (String dependency in module.dependencies) {
        visit(dependency);
      }
      stack.removeLast();
      marks[name] = 2;
      order.add(name);
    }

    for (String name in _modules.keys) {
      visit(name);
    }
    return order;
  }

  void _registerComponents(ModuleDefinition module) {
    if (container == null) {
      return;
    }
    ComponentScanner actualScanner = scanner ?? ComponentScanner();
    List<BeanDefinition> definitions = <BeanDefinition>[];
    if (module.libraries != null) {
      definitions.addAll(actualScanner.scanLibraries(module.libraries));
    }
    if (module.components != null) {
      for (Type type in module.components) {
        BeanDefinition definition = actualScanner.scanType(type);
        if (definition != null) {
          definitions.add(definition);
        }
      }
    }
    for (BeanDefinition definition in definitions) {
      if (container.containsBean(definition.name)) {
        // 同名组件已由别的模块注册：跳过而不是覆盖，避免隐式耦合
        continue;
      }
      container.registerDefinition(definition);
      if (eventBus != null && container.singletonNames.contains(definition.name)) {
        // 只对「注册即创建」的单例发事件；懒加载 Bean 在首次取用时才创建，
        // 这里不能为了发事件提前实例化它
        eventBus.publishQuietly(BeanCreatedEvent(
          beanName: definition.name,
          bean: container.getBean(definition.name),
        ));
      }
    }
  }

  void _publish(String eventName, String moduleName) {
    if (eventBus == null) {
      return;
    }
    // 模块事件走通用事件，避免为每个阶段都定义类
    eventBus.publishQuietly(ModuleLifecycleEvent(moduleName: moduleName, phase: eventName));
  }
}

/// 模块生命周期事件
class ModuleLifecycleEvent extends ApplicationEvent {
  final String moduleName;
  final String phase;

  ModuleLifecycleEvent({this.moduleName, this.phase, dynamic source}) : super(source: source);

  @override
  String toString() {
    return 'ModuleLifecycleEvent(module=$moduleName, phase=$phase)';
  }
}