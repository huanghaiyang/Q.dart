import 'dart:io';

import 'package:Q/src/Context.dart';
import 'package:Q/src/Request.dart';
import 'package:Q/src/ResponseEntry.dart';
import 'package:Q/src/aware/ContextAware.dart';
import 'package:Q/src/aware/StatusAware.dart';

String _FINE = 'fine';

abstract class Response extends StatusAware with ContextAware<Context> {
  set res(HttpResponse res);

  set request(Request request);

  set responseEntry(ResponseEntry responseEntry);

  HttpResponse get res;

  Request get request;

  ResponseEntry get responseEntry;

  /// 待写出的响应体（等同于 responseEntry.convertedResult）。
  /// 在 write 之前设置，可被 ResponseProcessor 观察到。
  dynamic get body;

  set body(dynamic body);

  /// 响应头，直连底层 HttpResponse.headers
  HttpHeaders get headers;

  /// status 的别名，与 HttpResponse.statusCode 语义保持一致
  int get statusCode;

  set statusCode(int statusCode);

  /// 响应是否已被写出。
  /// 一旦为 true，后续的响应处理器/路由不会再接管该请求。
  bool get committed;

  set committed(bool committed);

  factory Response([HttpResponse res, Request request, Context context, ResponseEntry responseEntry]) =>
      _Response(res, request, context, responseEntry);
}

class _Response implements Response {
  HttpResponse res_;

  Request request_;

  Context context_;

  int status_ = HttpStatus.ok;

  String _statusText = _FINE;

  ResponseEntry responseEntry_;

  bool _committed = false;

  _Response([this.res_, this.request_, this.context_, this.responseEntry_]);

  ResponseEntry _ensureResponseEntry() {
    this.responseEntry_ = this.responseEntry_ ?? ResponseEntry();
    return this.responseEntry_;
  }

  @override
  dynamic get body {
    return this.responseEntry_?.convertedResult;
  }

  @override
  set body(dynamic body) {
    this._ensureResponseEntry().convertedResult = body;
  }

  @override
  HttpHeaders get headers {
    return this.res_?.headers;
  }

  @override
  int get statusCode {
    return this.status;
  }

  @override
  set statusCode(int statusCode) {
    this.status = statusCode;
  }

  @override
  bool get committed {
    return this._committed;
  }

  @override
  set committed(bool committed) {
    this._committed = committed;
  }

  @override
  ResponseEntry get responseEntry {
    return this.responseEntry_;
  }

  @override
  Context get context {
    return this.context_;
  }

  @override
  Request get request {
    return this.request_;
  }

  @override
  HttpResponse get res {
    return this.res_;
  }

  @override
  set responseEntry(ResponseEntry responseEntry) {
    this.responseEntry_ = responseEntry;
  }

  @override
  set context(Context context) {
    this.context_ = context;
  }

  @override
  set request(Request request) {
    this.request_ = request;
  }

  @override
  set res(HttpResponse res) {
    this.res_ = res;
  }

  @override
  set status(int status) {
    this.status_ = status;
  }

  @override
  int get status {
    return this.status_;
  }

  @override
  set statusText(String statusText) {
    this._statusText = statusText;
  }

  @override
  String get statusText {
    return this._statusText;
  }
}
