import 'package:Q/src/openapi/OpenApiGenerator.dart';
import 'package:test/test.dart';

void main() {
  group('路径规范化', () {
    test('冒号参数转花括号', () {
      expect(OpenApiGenerator.normalizePath('/users/:id'), '/users/{id}');
      expect(OpenApiGenerator.normalizePath('/a/:x/b/:y'), '/a/{x}/b/{y}');
    });

    test('补前导斜杠', () {
      expect(OpenApiGenerator.normalizePath('users'), '/users');
    });

    test('通配符与根路径原样保留', () {
      expect(OpenApiGenerator.normalizePath('/ws/*'), '/ws/*');
      expect(OpenApiGenerator.normalizePath('/'), '/');
      expect(OpenApiGenerator.normalizePath(null), '/');
    });

    test('参数名去重且保序', () {
      expect(OpenApiGenerator.pathParameterNames('/a/:x/b/:y/:x'), ['x', 'y']);
      expect(OpenApiGenerator.pathParameterNames('/static'), isEmpty);
      expect(OpenApiGenerator.pathParameterNames(null), isEmpty);
    });
  });

  group('文档结构', () {
    test('空路由仍然产出合法骨架', () {
      Map<String, dynamic> document = OpenApiGenerator.generate(null);
      expect(document['openapi'], '3.0.3');
      expect(document['info']['title'], isNotNull);
      expect(document['paths'], isEmpty);
      expect(document.containsKey('servers'), isFalse);
    });

    test('自定义 info 覆盖默认值，extra 可扩展', () {
      Map<String, dynamic> document = OpenApiGenerator.generate(
        null,
        info: {'title': 'T', 'version': '9'},
        extra: {'tags': []},
      );
      expect(document['info']['title'], 'T');
      expect(document['tags'], isEmpty);
    });
  });
}