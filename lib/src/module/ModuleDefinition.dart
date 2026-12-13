import 'dart:mirrors';

/// 模块状态
enum ModuleState { REGISTERED, STARTING, STARTED, STOPPING, STOPPED, DISABLED, FAILED }

/// 一个可装配的模块。
///
/// 模块把「一组组件 + 依赖关系 + 启动/停止动作」打包起来，便于按需装配：
/// 测试里只装被测模块，生产里装全量。
class ModuleDefinition {
  /// 模块名，注册表内唯一
  final String name;

  /// 该模块要扫描的库（通常是 `reflectLibrary()` 得到的入口库）
  final List<LibraryMirror> libraries;

  /// 显式列出的组件类型（与 [libraries] 二选一或并用）
  final List<Type> components;

  /// 依赖的模块名：它们必须先启动
  final List<String> requires;

  /// 条件装配：返回 false 时跳过该模块
  final bool Function() condition;

  /// 启动钩子（组件注册并实例化之后调用）
  final void Function() onStart;

  /// 停止钩子（组件销毁之前调用）
  final void Function() onStop;

  /// 诊断描述
  final String description;

  ModuleState state = ModuleState.REGISTERED;

  ModuleDefinition({
    this.name,
    this.libraries,
    this.components,
    this.requires,
    this.condition,
    this.onStart,
    this.onStop,
    this.description,
  });

  /// 是否被条件装配允许
  bool isEnabled() {
    if (condition == null) {
      return true;
    }
    try {
      return condition() == true;
    } catch (e) {
      return false;
    }
  }

  List<String> get dependencies => requires == null ? const <String>[] : List.unmodifiable(requires);

  List<Type> get componentTypes => components == null ? const <Type>[] : List.unmodifiable(components);

  @override
  String toString() {
    return 'ModuleDefinition(name=$name, requires=$requires, state=${state.toString().split(".").last})';
  }
}

/// 模块注册表异常
class ModuleException implements Exception {
  final String message;
  final List<String> chain;

  ModuleException(this.message, {this.chain});

  @override
  String toString() {
    if (chain == null || chain.isEmpty) {
      return 'ModuleException: $message';
    }
    return 'ModuleException: $message（链路：${chain.join(" -> ")}）';
  }
}