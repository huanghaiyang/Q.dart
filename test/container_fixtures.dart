import 'package:Q/src/container/BeanScope.dart';
import 'package:Q/src/container/annotation/Annotations.dart';

/// 容器/扫描测试用的组件定义。
///
/// 单独一个文件：`ComponentScanner.scanLibrary` 需要一个库，
/// 把这个库当成「业务包」来扫描，避免测试里反射到整个 Q 库。

/// 仓库接口，用于验证「按接口类型注入」
abstract class TestRepository {
  String find(int id);
}

@Service('testRepository')
class TestRepositoryImpl implements TestRepository {
  @override
  String find(int id) {
    return 'item-$id';
  }
}

/// 构造器注入 + 字段 @ConfigValue + 生命周期方法
@Service()
class TestUserService {
  final TestRepository repository;

  @ConfigValue('app.user.prefix:user-')
  String prefix;

  bool initialized = false;
  bool destroyed = false;
  int describeCount = 0;

  TestUserService(this.repository);

  String describe(int id) {
    describeCount++;
    return '$prefix${repository.find(id)}';
  }

  @PostConstruct()
  void init() {
    initialized = true;
  }

  @PreDestroy()
  void dispose() {
    destroyed = true;
  }
}

/// 原型作用域的组件
@BeanComponentScope(BeanScope.PROTOTYPE)
@Service('prototypeTask')
class PrototypeTask {
  static int created = 0;

  PrototypeTask() {
    created++;
  }
}

/// 带 @Primary 与 @Order 的组件
@Primary()
@Order(5)
@Service('primaryNotifier')
class PrimaryNotifier {
  String ping() => 'primary';
}

/// 过滤用的非组件类
class NotAComponent {
  String ping() => 'plain';
}

/// 用于验证 enum 配置注入
enum TestLevel { LOW, MEDIUM, HIGH }

