/// Bean 的作用域
enum BeanScope {
  /// 容器内唯一实例（默认）
  SINGLETON,

  /// 每次获取都创建新实例
  PROTOTYPE,
}