import 'package:Q/src/container/BeanScope.dart';

/// 标记一个类为组件（可被 [ComponentScanner] 扫描注册）。
///
/// `@Component()` / `@Component('userService')` 中省略名称时按类名推导。
class Component {
  final String value;

  const Component([this.value]);
}

/// 语义化别名：业务层组件
class Service {
  final String value;

  const Service([this.value]);
}

/// 语义化别名：数据访问组件
class Repository {
  final String value;

  const Repository([this.value]);
}

/// 语义化别名：控制器
///
/// 说明：项目里已有 `@Controller('name')`（路由控制器标记），
/// 组件扫描复用那一个，不再重复定义同名类，避免 `package:Q/Q.dart`
/// 导出时产生歧义。
///

/// 按类型注入依赖。
///
/// 可用于字段；[qualifier] 用于同类型多候选时精确选择。
class Autowired {
  final String qualifier;

  const Autowired([this.qualifier]);
}

/// 限定符，配合 [Autowired] 使用
class Qualifier {
  final String value;

  const Qualifier(this.value);
}

/// 从配置注入值。
///
/// `@ConfigValue('server.sessionTimeout')`；
/// `@ConfigValue('server.sessionTimeout:30')` 冒号后是缺省值。
///
/// 命名不叫 `Value`：`package:Q/Q.dart` 已经有 `Value`（查询参数抽象），
/// 两个同名类一起导出会让使用方无法引用。
class ConfigValue {
  final String key;

  const ConfigValue(this.key);
}

/// 创建完成后执行（必须无参）
class PostConstruct {
  const PostConstruct();
}

/// 容器关闭时执行（必须无参）
class PreDestroy {
  const PreDestroy();
}

/// 同类型多候选时的优先者
class Primary {
  const Primary();
}

/// 排序列值，越小越靠前
class Order {
  final int value;

  const Order(this.value);
}

/// 显式指定作用域
class BeanComponentScope {
  final BeanScope value;

  const BeanComponentScope([this.value = BeanScope.SINGLETON]);
}

/// 扫描时忽略某个类
class IgnoreComponent {
  const IgnoreComponent();
}