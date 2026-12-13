library q_container;

export 'package:Q/src/container/BeanContainer.dart';
export 'package:Q/src/container/BeanDefinition.dart';
export 'package:Q/src/container/BeanScope.dart';
export 'package:Q/src/container/ComponentScanner.dart';
export 'package:Q/src/container/ContainerException.dart';
export 'package:Q/src/container/DefaultBeanContainer.dart';
export 'package:Q/src/container/PropertyResolver.dart';
export 'package:Q/src/container/ReflectiveBeanFactory.dart';
export 'package:Q/src/container/TypeConverter.dart';
// 注解里的 Repository 与 src/database/Repository.dart 同名，
// 聚合导出时隐藏掉一边，避免 package:Q/Q.dart 出现歧义导出。
// 需要注解版时直接从 container/annotation/Annotations.dart 导入。
export 'package:Q/src/container/annotation/Annotations.dart' hide Repository;