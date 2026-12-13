import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';

import '../../core/api/radio_api.dart';
import '../../core/api/thmr_api.dart';
import '../../core/config.dart';

class BrowserLoginException implements Exception {
  const BrowserLoginException(this.message);

  final String message;
}

/// 仅在本地回调中接收一次性授权码，会话由客户端从账号服务换取。
class BrowserLogin {
  BrowserLogin({
    required this.open,
    String? baseUrl,
    this.timeout = const Duration(minutes: 10),
  })  : _base = Uri.parse(baseUrl ?? appConfig.thmrBaseUrl),
        _api = ThmrApi(baseUrl: baseUrl);

  final Future<bool> Function(Uri uri) open;
  final Duration timeout;
  final Uri _base;
  final ThmrApi _api;
  final _callback = Completer<({String? code, String? error})?>();
  final _state = _randomValue();
  final _verifier = _randomValue();
  HttpServer? _server;

  Future<String?> run() async {
    if (_base.scheme != 'https' &&
        !(_base.scheme == 'http' && _base.host == '127.0.0.1')) {
      throw const BrowserLoginException('浏览器登录需要 HTTPS 账号服务');
    }
    try {
      await _api.checkDesktopLoginAvailable();
      if (_callback.isCompleted) return null;
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      if (_callback.isCompleted) {
        await server.close(force: true);
        return null;
      }
      _server = server;
      server.listen(_handleRequest);

      final challenge = _base64(sha256.convert(ascii.encode(_verifier)).bytes);
      final loginUri = _base.replace(
        path:
            '${_base.path.replaceFirst(RegExp(r'/$'), '')}/api/auth/desktop/login',
        queryParameters: {
          'port': '${server.port}',
          'state': _state,
          'challenge': challenge,
        },
        fragment: '',
      );
      await _launchBrowser(loginUri);

      final result = await _callback.future.timeout(timeout);
      if (result == null) return null;
      if (result.error != null) {
        throw BrowserLoginException(
            result.error == 'cancelled' ? '已取消浏览器授权' : '浏览器授权失败，请重试');
      }
      return await _api.exchangeDesktopLoginCode(result.code!, _verifier);
    } on TimeoutException {
      throw const BrowserLoginException('登录等待超时，请重新打开浏览器');
    } on SocketException {
      throw const BrowserLoginException('无法建立本地登录回调，请重试');
    } on ApiException catch (error) {
      if ([200, 404, 405, 503].contains(error.statusCode)) {
        throw const BrowserLoginException('账号服务暂未启用浏览器登录，请更新服务后重试');
      }
      rethrow;
    } finally {
      _api.close();
      await _closeServer(force: false);
    }
  }

  Future<void> _launchBrowser(Uri uri) async {
    try {
      if (await open(uri).timeout(const Duration(seconds: 15))) return;
    } on TimeoutException {
      throw const BrowserLoginException('打开系统浏览器超时，请重试');
    } catch (_) {
      // 各平台的启动器可能返回 false 或抛出异常，统一给出浏览器设置提示。
    }
    throw const BrowserLoginException('无法打开系统浏览器，请检查默认浏览器设置');
  }

  void cancel() {
    if (!_callback.isCompleted) _callback.complete(null);
    _api.close();
    unawaited(_closeServer(force: true));
  }

  Future<void> _closeServer({required bool force}) async {
    final server = _server;
    _server = null;
    await server?.close(force: force);
  }

  Future<void> _handleRequest(HttpRequest request) async {
    Map<String, List<String>> params;
    try {
      params = request.uri.queryParametersAll;
    } on FormatException {
      params = const {};
    }
    final states = params['state'];
    final codes = params['code'];
    final errors = params['error'];
    final code = codes?.length == 1 ? codes!.single : null;
    final error = errors?.length == 1 ? errors!.single : null;
    final valid = !_callback.isCompleted &&
        request.method == 'GET' &&
        request.uri.path == '/callback' &&
        request.headers.value(HttpHeaders.hostHeader) ==
            '127.0.0.1:${_server?.port}' &&
        states?.length == 1 &&
        states!.single == _state &&
        ((errors == null &&
                code != null &&
                RegExp(r'^[A-Za-z0-9_-]{43}$').hasMatch(code)) ||
            (codes == null &&
                (error == 'cancelled' || error == 'oauth_failed')));

    final response = request.response
      ..headers.set(HttpHeaders.cacheControlHeader, 'no-store')
      ..headers.set('Referrer-Policy', 'no-referrer')
      ..headers.set('Content-Security-Policy', "default-src 'none'")
      ..headers.contentType = ContentType.html
      ..statusCode = valid ? HttpStatus.ok : HttpStatus.badRequest;
    final message =
        valid ? '已收到授权结果，请返回 THMR 查看登录状态。' : '此登录回调无效，请在 THMR 中重新发起登录。';
    response.add(utf8.encode(
        '<!doctype html><html lang="zh"><meta charset="utf-8">'
        '<meta name="viewport" content="width=device-width, initial-scale=1">'
        '<title>THMR 登录</title><p>$message</p></html>'));
    if (valid) _callback.complete((code: code, error: error));
    try {
      await response.close();
    } on IOException {
      // 浏览器可能已关闭页面，授权码仍由服务端独立验证。
    }
  }

  static String _randomValue() {
    final random = Random.secure();
    return _base64(List.generate(32, (_) => random.nextInt(256)));
  }

  static String _base64(List<int> bytes) =>
      base64UrlEncode(bytes).replaceAll('=', '');
}
