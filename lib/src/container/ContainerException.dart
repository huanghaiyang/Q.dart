/// 容器/装配相关的异常基类。
///
/// 单独成体系，便于应用层统一捕获「装配期错误」而不误伤业务异常。
class ContainerException implements Exception {
  final String message;

  ContainerException(this.message);

  @override
  String toString() => '${runtimeType.toString()}: $message';
}

/// 找不到指定 Bean
class NoSuchBeanException extends ContainerException {
  final String name;
  final String type;

  NoSuchBeanException({this.name, this.type})
      : super(name != null
            ? '没有名为 "$name" 的 Bean（检查注册名称与 @Component 的 value）'
            : '没有类型为 $type 的 Bean（检查是否注册/扫描到该类）');
}

/// 同类型有多个候选且没有 primary
class NoUniqueBeanException extends ContainerException {
  final String type;
  final List<String> candidates;

  NoUniqueBeanException({this.type, this.candidates})
      : super('类型 $type 有 ${candidates?.length ?? 0} 个候选 Bean：${candidates?.join(", ")}；'
            '请指定名称、加 @Primary，或用限定符区分');
}

/// 循环依赖
class CircularDependencyException extends ContainerException {
  final List<String> chain;

  CircularDependencyException(this.chain)
      : super('检测到循环依赖：${chain.join(" -> ")}');
}

/// Bean 定义本身非法或重复
class BeanDefinitionException extends ContainerException {
  final String beanName;

  BeanDefinitionException(String message, {this.beanName}) : super(message);
}

/// Bean 创建/初始化过程失败
class BeanCreationException extends ContainerException {
  final String beanName;
  final dynamic cause;

  BeanCreationException(this.beanName, this.cause)
      : super('创建 Bean "$beanName" 失败：$cause');
}