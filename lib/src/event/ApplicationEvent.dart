/// 事件基类。
///
/// 所有事件带一个 [timestamp]（毫秒）和 [source]，便于日志与排查；
/// 事件对象应当**不可变**，监听方只读不写。
class ApplicationEvent {
  /// 事件发生时间（毫秒时间戳）
  final int timestamp;

  /// 事件源，通常是发布者自身；可为空
  final dynamic source;

  ApplicationEvent({this.source, int timestamp})
      : timestamp = timestamp ?? DateTime.now().millisecondsSinceEpoch;

  /// 事件名，默认用运行时类型名
  String get eventName {
    String raw = runtimeType.toString();
    int generic = raw.indexOf('<');
    if (generic > 0) {
      raw = raw.substring(0, generic);
    }
    int dot = raw.lastIndexOf('.');
    return dot >= 0 ? raw.substring(dot + 1) : raw;
  }

  @override
  String toString() {
    return '$eventName(timestamp=$timestamp)';
  }
}

/// 应用启动完成
class ApplicationReadyEvent extends ApplicationEvent {
  ApplicationReadyEvent({dynamic source}) : super(source: source);
}

/// 应用开始关闭
class ApplicationShutdownEvent extends ApplicationEvent {
  ApplicationShutdownEvent({dynamic source}) : super(source: source);
}

/// Bean 创建完成
class BeanCreatedEvent extends ApplicationEvent {
  final String beanName;
  final dynamic bean;

  BeanCreatedEvent({this.beanName, this.bean, dynamic source}) : super(source: source);

  @override
  String toString() {
    return 'BeanCreatedEvent(beanName=$beanName)';
  }
}

/// 容器关闭完成
class ContainerClosedEvent extends ApplicationEvent {
  ContainerClosedEvent({dynamic source}) : super(source: source);
}