import 'package:Q/src/utils/ConfigureUtil.dart';
import 'package:test/test.dart';

/// 配置列表解析单元测试。
///
/// 背景：自定义 YAML 解析器会把 flow 风格列表 `[a, b]` 拆成
/// `"[a"` 与 `"b]"` 两段字符串，`convertToListString` 原样返回后，
/// 所有按列表消费的配置（CORS 方法、XSS 保护类型、CSRF 保护方法…）
/// 都拿到带方括号的坏值，表现为「配置写了但不生效」。
void main() {
  group('convertToListString', () {
    test('null 原样返回', () {
      expect(ConfigureUtil.convertToListString(null), isNull);
    });

    test('普通列表逐项保留', () {
      expect(ConfigureUtil.convertToListString(['GET', 'POST']), ['GET', 'POST']);
    });

    test('flow 风格被拆碎后修复方括号', () {
      expect(
        ConfigureUtil.convertToListString(['[application/json', 'application/x-www-form-urlencoded]']),
        ['application/json', 'application/x-www-form-urlencoded'],
      );
    });

    test('嵌套列表被摊平', () {
      expect(
        ConfigureUtil.convertToListString([
          ['a', 'b']
        ]),
        ['a', 'b'],
      );
    });

    test('逗号分隔字符串被拆分', () {
      expect(ConfigureUtil.convertToListString('a, b ,c'), ['a', 'b', 'c']);
    });

    test('完整方括号字符串被拆分并去括号', () {
      expect(ConfigureUtil.convertToListString('[a, b]'), ['a', 'b']);
    });

    test('空串与空白项被丢弃', () {
      expect(ConfigureUtil.convertToListString(['a', '', '  ']), ['a']);
    });

    test('数字项转成字符串', () {
      expect(ConfigureUtil.convertToListString([1, 2]), ['1', '2']);
    });
  });
}