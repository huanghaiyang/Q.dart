import 'dart:io';

import 'package:Q/src/exception/XssDetectedException.dart';
import 'package:Q/src/security/xss/XssBodySanitizer.dart';
import 'package:Q/src/security/xss/XssFilter.dart';
import 'package:test/test.dart';

/// 请求体 XSS 过滤单元测试。
void main() {
  group('XssBodySanitizer 拦截模式', () {
    test('顶层字符串命中即抛异常并给出字段名', () {
      expect(
        () => XssBodySanitizer.sanitize({'name': '<script>alert(1)</script>'}, blockRequest: true),
        throwsA(predicate((e) => e is XssDetectedException && e.field == 'name')),
      );
    });

    test('嵌套 Map 报出点号路径', () {
      expect(
        () => XssBodySanitizer.sanitize({
          'profile': {'bio': '<img src=x onerror=alert(1)>'}
        }, blockRequest: true),
        throwsA(predicate((e) => e is XssDetectedException && e.field == 'profile.bio')),
      );
    });

    test('List 内元素报出下标路径', () {
      expect(
        () => XssBodySanitizer.sanitize({
          'tags': ['ok', '<iframe src=x>']
        }, blockRequest: true),
        throwsA(predicate((e) => e is XssDetectedException && e.field == 'tags[1]')),
      );
    });

    test('普通文本不误伤：one = 1 / only = true', () {
      Map data = {'note': 'one = 1', 'flag': 'only = true', 'text': 'content = 100'};
      expect(XssBodySanitizer.sanitize(data, blockRequest: true), data);
    });

    test('空 Map 直接返回', () {
      Map data = {};
      expect(XssBodySanitizer.sanitize(data, blockRequest: true), isEmpty);
    });
  });

  group('XssBodySanitizer 净化模式', () {
    test('命中的字符串被清洗而不是抛错', () {
      Map result = XssBodySanitizer.sanitize({'bio': '<script>alert(1)</script>hello'}, blockRequest: false);
      expect(result['bio'], isNot(contains('<script')));
      expect(result['bio'], contains('hello'));
    });

    test('正常字段原样保留', () {
      Map result = XssBodySanitizer.sanitize({
        'name': 'alice',
        'age': 30,
        'ok': true
      }, blockRequest: false);
      expect(result['name'], 'alice');
      expect(result['age'], 30);
      expect(result['ok'], isTrue);
    });
  });

  group('XssBodySanitizer content-type 过滤', () {
    test('不在保护列表内的类型跳过检查', () {
      Map data = {'raw': '<script>alert(1)</script>'};
      Map result = XssBodySanitizer.sanitize(
        data,
        blockRequest: true,
        protectedContentTypes: ['application/json'],
        contentType: ContentType('text', 'plain'),
      );
      expect(result['raw'], '<script>alert(1)</script>');
    });

    test('保护列表匹配 mimeType（忽略 charset）', () {
      expect(
        () => XssBodySanitizer.sanitize(
          {'a': '<script>x</script>'},
          blockRequest: true,
          protectedContentTypes: ['application/json'],
          contentType: ContentType('application', 'json', charset: 'utf-8'),
        ),
        throwsA(isA<XssDetectedException>()),
      );
    });

    test('保护列表为空表示不限制类型', () {
      expect(
        () => XssBodySanitizer.sanitize(
          {'a': '<script>x</script>'},
          blockRequest: true,
          protectedContentTypes: [],
          contentType: ContentType('text', 'plain'),
        ),
        throwsA(isA<XssDetectedException>()),
      );
    });
  });

  group('XssFilter 特征识别', () {
    test('识别脚本标签与事件处理器', () {
      expect(XssFilter.containsXss('<script>alert(1)</script>'), isTrue);
      expect(XssFilter.containsXss('<img src=x onerror=alert(1)>'), isTrue);
      expect(XssFilter.containsXss('a:javascript:alert(1)'), isTrue);
    });

    test('不误判普通英文文本', () {
      expect(XssFilter.containsXss('one = 1'), isFalse);
      expect(XssFilter.containsXss('only = true'), isFalse);
      expect(XssFilter.containsXss('content = 100'), isFalse);
      expect(XssFilter.containsXss('the onion = vegetable'), isFalse);
    });

    test('sanitize 保留普通文本中的等号语句', () {
      expect(XssFilter.sanitize('one = 1'), 'one = 1');
    });
  });
}