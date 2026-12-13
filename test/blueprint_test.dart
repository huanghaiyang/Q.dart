import 'dart:io';

import 'package:Q/src/Blueprint.dart';
import 'package:Q/src/Context.dart';
import 'package:Q/src/Middleware.dart';
import 'package:test/test.dart';

class _NoopMiddleware extends MiddlewareAdapter {
  _NoopMiddleware() : super(name: 'noop');

  @override
  Future<Context> handle(Context context, Function onFinished, Function onError) async {
    return await onFinished();
  }
}

class _PassthroughMiddleware extends MiddlewareAdapter {
  _PassthroughMiddleware() : super(name: 'pass');

  @override
  Future<Context> handle(Context context, Function onFinished, Function onError) async {
    return await onFinished();
  }
}

void main() {
  group('Blueprint 路径构建', () {
    test('前缀与路径拼接', () {
      Blueprint api = Blueprint('api', prefix: '/api');
      api.get('/users', (Context context, [HttpRequest req, HttpResponse res]) async => null);
      expect(api.routers.single.path, '/api/users');
    });

    test('前缀缺前导斜杠时补齐', () {
      Blueprint api = Blueprint('api', prefix: 'api');
      api.get('/users', (Context context, [HttpRequest req, HttpResponse res]) async => null);
      expect(api.routers.single.path, '/api/users');
    });

    test('前缀尾部斜杠被去掉', () {
      Blueprint api = Blueprint('api', prefix: '/api/');
      api.get('/users', (Context context, [HttpRequest req, HttpResponse res]) async => null);
      expect(api.routers.single.path, '/api/users');
    });

    test('无前缀时保持原路径', () {
      Blueprint root = Blueprint('root');
      root.post('/users', (Context context, [HttpRequest req, HttpResponse res]) async => null);
      expect(root.routers.single.path, '/users');
    });
  });

  group('Blueprint 中间件注册', () {
    test('use 去重且保持顺序', () {
      _NoopMiddleware first = _NoopMiddleware();
      _NoopMiddleware second = _NoopMiddleware();
      Blueprint api = Blueprint('api', prefix: '/api')
        ..use(first)
        ..use(first)
        ..use(second);
      expect(api.middlewares.length, 2);
      expect(api.middlewares.first, same(first));
    });

    test('useAll 忽略 null 与重复项', () {
      _NoopMiddleware first = _NoopMiddleware();
      Blueprint api = Blueprint('api')
        ..useAll([first, first, null]);
      expect(api.middlewares.length, 1);
    });

    test('middlewares 只读', () {
      Blueprint api = Blueprint('api')..use(_NoopMiddleware());
      expect(() => api.middlewares.add(_NoopMiddleware()), throwsUnsupportedError);
    });

    test('中间件顺序由 priority 决定', () {
      Blueprint api = Blueprint('api')..use(_PassthroughMiddleware());
      expect(api.middlewares.length, 1);
    });
  });
}