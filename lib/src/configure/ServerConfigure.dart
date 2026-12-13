import 'package:Q/src/ApplicationConfiguration.dart';
import 'package:Q/src/configure/AbstractConfigure.dart';
import 'package:Q/src/configure/ApplicationConfigurationNames.dart';
import 'package:Q/src/utils/ConfigureUtil.dart';

abstract class ServerConfigure extends AbstractConfigure {
  factory ServerConfigure() => _ServerConfigure();

  int get sessionTimeout;

  int get connectionTimeout;
  
  int get maxConcurrentConnections;

  /// 单个请求体允许的最大字节数，超出时返回 `413`。
  int get maxRequestBodySize;
}

class _ServerConfigure implements ServerConfigure {
  int sessionTimeout_ = 30;

  int connectionTimeout_ = 30;
  
  int maxConcurrentConnections_ = 2000;

  int maxRequestBodySize_ = DEFAULT_MAX_REQUEST_BODY_SIZE;

  /// 默认 10MB：足够常规 JSON/表单，又不至于被一个大包直接吃光内存。
  static const int DEFAULT_MAX_REQUEST_BODY_SIZE = 10 * 1024 * 1024;

  @override
  int get sessionTimeout {
    return sessionTimeout_;
  }

  @override
  int get connectionTimeout {
    return connectionTimeout_;
  }
  
  @override
  int get maxConcurrentConnections {
    return maxConcurrentConnections_;
  }

  @override
  int get maxRequestBodySize {
    return maxRequestBodySize_;
  }

  @override
  Future<dynamic> init(dynamic applicationConfiguration) async {
    // 从配置中获取会话超时时间，如果不存在则使用默认值 30 秒
    sessionTimeout_ = ConfigureUtil.parseIntConfig(
      applicationConfiguration.get(SERVER_SESSION_TIMEOUT),
      30,
      'sessionTimeout'
    );

    // 从配置中获取连接超时时间，如果不存在则使用默认值 30 秒
    connectionTimeout_ = ConfigureUtil.parseIntConfig(
      applicationConfiguration.get(SERVER_CONNECTION_TIMEOUT),
      30,
      'connectionTimeout'
    );
    
    // 从配置中获取最大并发连接数，如果不存在则使用默认值 1000
    maxConcurrentConnections_ = ConfigureUtil.parseIntConfig(
      applicationConfiguration.get(SERVER_MAX_CONCURRENT_CONNECTIONS),
      1000,
      'maxConcurrentConnections'
    );

    // 请求体上限：允许写成 10485760 或 "10mb"/"512kb" 这样的可读形式
    maxRequestBodySize_ = _parseSize(
      applicationConfiguration.get(SERVER_MAX_REQUEST_BODY_SIZE),
      DEFAULT_MAX_REQUEST_BODY_SIZE
    );
  }

  static int _parseSize(dynamic value, int defaultValue) {
    if (value == null) return defaultValue;
    if (value is int) return value > 0 ? value : defaultValue;
    String text = value.toString().trim().toLowerCase();
    if (text.isEmpty) return defaultValue;
    RegExpMatch match = RegExp(r'^(\d+)\s*(b|bytes|kb|mb|gb)?$').firstMatch(text);
    if (match == null) {
      print('Warning: Invalid maxRequestBodySize value, using default: $defaultValue');
      return defaultValue;
    }
    int number = int.tryParse(match.group(1));
    if (number == null || number <= 0) return defaultValue;
    String unit = match.group(2);
    switch (unit) {
      case 'kb':
        return number * 1024;
      case 'mb':
        return number * 1024 * 1024;
      case 'gb':
        return number * 1024 * 1024 * 1024;
      default:
        return number;
    }
  }
}
