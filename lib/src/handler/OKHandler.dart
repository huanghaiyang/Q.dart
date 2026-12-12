import 'dart:io';

import 'package:Q/src/Application.dart';
import 'package:Q/src/Context.dart';
import 'package:Q/src/handler/HandlerAdapter.dart';

class OKHandler implements HandlerAdapter {
  OKHandler._();

  static OKHandler _instance;

  static OKHandler instance() {
    return _instance ?? (_instance = OKHandler._());
  }

  @override
  Future<Context> handle(Context context) async {
    HttpResponse httpResponse = context.response.res;
    httpResponse.statusCode = context.response.status;
    var applicationContext = Application.getApplicationContext();
    httpResponse.headers.contentType = context?.router?.produceType != null
        ? context.router.produceType
        : applicationContext?.configuration?.httpResponseConfigure?.defaultProducedType ?? ContentType.json;
    dynamic body = context.response.responseEntry?.convertedResult;
    // 压缩等响应处理器会把结果转成字节流
    if (body is List<int>) {
      httpResponse.add(body);
    } else if (body != null) {
      httpResponse.write(body);
    }
    context.response.committed = true;
    return context;
  }
}
