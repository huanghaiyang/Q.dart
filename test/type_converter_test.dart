import 'package:Q/src/container/ContainerException.dart';
import 'package:Q/src/container/TypeConverter.dart';
import 'package:test/test.dart';

import 'container_fixtures.dart';

/// 配置值类型转换单元测试。
///
/// 重点：`@ConfigValue` 拿到的可能是 YAML 解析出的任意动态值，
/// 转错类型比抛错更难查，因此每个分支都要有明确的成败断言。
void main() {
  group('标量', () {
    test('int 从字符串/数字转换；小数文本视为配置错误', () {
      expect(TypeConverter.convert('42', int), 42);
      expect(TypeConverter.convert(7, int), 7);
      expect(TypeConverter.convert(3.9, int), 3);
      expect(() => TypeConverter.convert('3.9', int), throwsA(isA<TypeConversionException>()));
    });

    test('int 非法值抛 TypeConversionException', () {
      expect(() => TypeConverter.convert('abc', int), throwsA(isA<TypeConversionException>()));
    });

    test('double 转换', () {
      expect(TypeConverter.convert('1.5', double), 1.5);
      expect(TypeConverter.convert(2, double), 2.0);
    });

    test('num 转换', () {
      expect(TypeConverter.convert('8', num), 8);
    });

    test('bool 接受常见写法', () {
      expect(TypeConverter.convert('true', bool), isTrue);
      expect(TypeConverter.convert('TRUE', bool), isTrue);
      expect(TypeConverter.convert('1', bool), isTrue);
      expect(TypeConverter.convert('yes', bool), isTrue);
      expect(TypeConverter.convert('off', bool), isFalse);
      expect(TypeConverter.convert(0, bool), isFalse);
    });

    test('bool 非法值抛错', () {
      expect(() => TypeConverter.convert('maybe', bool), throwsA(isA<TypeConversionException>()));
    });

    test('String 转换保留原文', () {
      expect(TypeConverter.convert(123, String), '123');
      expect(TypeConverter.convert('abc', String), 'abc');
    });

    test('null 原样返回（由调用方决定缺省语义）', () {
      expect(TypeConverter.convert(null, int), isNull);
    });
  });

  group('Duration', () {
    test('支持 ms/s/m/h/d 后缀', () {
      expect(TypeConverter.parseDuration('500ms'), const Duration(milliseconds: 500));
      expect(TypeConverter.parseDuration('5s'), const Duration(seconds: 5));
      expect(TypeConverter.parseDuration('2m'), const Duration(minutes: 2));
      expect(TypeConverter.parseDuration('1h'), const Duration(hours: 1));
      expect(TypeConverter.parseDuration('1d'), const Duration(days: 1));
    });

    test('纯数字按毫秒处理', () {
      expect(TypeConverter.parseDuration('1500'), const Duration(milliseconds: 1500));
    });

    test('非法时长抛错', () {
      expect(() => TypeConverter.parseDuration('5weeks'), throwsA(isA<TypeConversionException>()));
    });
  });

  group('集合', () {
    test('List 从 List 与逗号分隔字符串转换', () {
      expect(TypeConverter.convert(<String>['a', 'b'], List), <String>['a', 'b']);
      expect(TypeConverter.convert('a,b, c', List), <String>['a', 'b', 'c']);
    });

    test('Set 去重', () {
      dynamic result = TypeConverter.convert('a,a,b', Set);
      expect(result is Set, isTrue);
      expect(result.length, 2);
    });

    test('Map 原样返回 Map 实例', () {
      Map<String, dynamic> source = <String, dynamic>{'a': 1};
      expect(TypeConverter.convert(source, Map), same(source));
    });

    test('无法转换的目标类型保留原值而不是静默变形', () {
      Object marker = Object();
      expect(identical(TypeConverter.convert(marker, DateTime), marker), isTrue);
    });
  });

  group('枚举', () {
    test('按名称匹配（大小写敏感）', () {
      expect(TypeConverter.convert('LOW', TestLevel), TestLevel.LOW);
      expect(TypeConverter.convert('HIGH', TestLevel), TestLevel.HIGH);
    });

    test('不支持枚举类名或小写', () {
      expect(() => TypeConverter.convert('low', TestLevel), throwsA(isA<TypeConversionException>()));
    });

    test('错误信息里列出可选值', () {
      expect(
        () => TypeConverter.convert('URGENT', TestLevel),
        throwsA(predicate((dynamic error) =>
            error is TypeConversionException && error.toString().contains('LOW'))),
      );
    });

    test('已经是枚举值时直接返回', () {
      expect(TypeConverter.convert(TestLevel.MEDIUM, TestLevel), TestLevel.MEDIUM);
    });
  });
}