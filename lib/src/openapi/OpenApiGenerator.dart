import 'package:Q/src/Router.dart';

/// 从已注册路由生成 OpenAPI 3.0 文档
///
/// 只做「结构可读」的骨架：路径、方法、路径参数、产出类型、operationId。
/// 请求体 schema 这类信息框架无法从闭包推断，需要业务侧在 [extra] 里补充。
///
/// ```dart
/// app.enableOpenApi(info: {'title': 'Q.dart API', 'version': '1.0.0'});
/// // GET /openapi.json
/// ```
class OpenApiGenerator {
  /// 把 `/users/:id` 这种路由器写法转成 OpenAPI 的 `/users/{id}`
  static String normalizePath(String path) {
    if (path == null || path.isEmpty) {
      return '/';
    }
    String normalized = path.replaceAllMapped(RegExp(r':([A-Za-z_][A-Za-z0-9_]*)'), (Match match) {
      return '{${match.group(1)}}';
    });
    // `*` 通配在 OpenAPI 里没有直接对应语法，原样保留便于人工识别
    return normalized.startsWith('/') ? normalized : '/$normalized';
  }

  /// 抽取路径参数名（保持出现顺序、去重）
  static List<String> pathParameterNames(String path) {
    if (path == null) {
      return <String>[];
    }
    List<String> names = <String>[];
    for (Match match in RegExp(r':([A-Za-z_][A-Za-z0-9_]*)').allMatches(path)) {
      String name = match.group(1);
      if (!names.contains(name)) {
        names.add(name);
      }
    }
    return names;
  }

  static Map<String, dynamic> generate(
    List<Router> routers, {
    Map<String, dynamic> info,
    List<Map<String, dynamic>> servers,
    Map<String, dynamic> extra,
  }) {
    Map<String, dynamic> paths = <String, dynamic>{};
    for (Router router in routers ?? <Router>[]) {
      String openApiPath = normalizePath(router.path);
      String method = router.methodName == null ? 'get' : router.methodName.toLowerCase();
      Map<String, dynamic> operation = <String, dynamic>{
        'operationId': _operationId(router, method, openApiPath),
        'responses': <String, dynamic>{
          '200': <String, dynamic>{
            'description': 'OK',
            if (router.produceType != null)
              'content': <String, dynamic>{
                router.produceType.mimeType: <String, dynamic>{'schema': <String, dynamic>{'type': 'object'}},
              },
          },
        },
      };
      List<String> parameters = pathParameterNames(router.path);
      if (parameters.isNotEmpty) {
        operation['parameters'] = parameters
            .map((String name) => <String, dynamic>{
                  'name': name,
                  'in': 'path',
                  'required': true,
                  'schema': <String, dynamic>{'type': 'string'},
                })
            .toList();
      }
      Map<String, dynamic> pathItem = paths[openApiPath] ?? <String, dynamic>{};
      pathItem[method] = operation;
      paths[openApiPath] = pathItem;
    }

    Map<String, dynamic> document = <String, dynamic>{
      'openapi': '3.0.3',
      'info': info ??
          <String, dynamic>{
            'title': 'Q.dart Application API',
            'version': '1.0.0',
          },
      'paths': paths,
    };
    if (servers != null && servers.isNotEmpty) {
      document['servers'] = servers;
    }
    if (extra != null) {
      document.addAll(extra);
    }
    return document;
  }

  static String _operationId(Router router, String method, String path) {
    if (router.name != null && router.name.isNotEmpty) {
      return router.name;
    }
    String slug = path
        .replaceAll('{', '')
        .replaceAll('}', '')
        .replaceAll('/', '_')
        .replaceAll(RegExp(r'[^A-Za-z0-9_]'), '');
    return '$method$slug';
  }
}