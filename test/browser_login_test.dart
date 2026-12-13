import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:thmr_app/features/account/browser_login.dart';

void main() {
  late HttpServer backend;
  late HttpClient client;
  late int probeStatus;
  late List<Map<String, dynamic>> exchanges;

  setUp(() async {
    client = HttpClient();
    probeStatus = HttpStatus.noContent;
    exchanges = [];
    backend = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    backend.listen((request) async {
      if (request.method == 'HEAD' &&
          request.uri.path == '/api/auth/desktop/login') {
        request.response.statusCode = probeStatus;
      } else if (request.method == 'POST' &&
          request.uri.path == '/api/auth/desktop/exchange') {
        exchanges.add(jsonDecode(await utf8.decoder.bind(request).join())
            as Map<String, dynamic>);
        request.response
          ..headers.contentType = ContentType.json
          ..write(jsonEncode({'token': 'app-session'}));
      } else {
        request.response.statusCode = HttpStatus.notFound;
      }
      await request.response.close();
    });
  });

  tearDown(() async {
    client.close(force: true);
    await backend.close(force: true);
  });

  String getBaseUrl() => 'http://127.0.0.1:${backend.port}';

  Future<HttpClientResponse> callback(Uri login, Map<String, String> params,
      {String path = '/callback'}) async {
    final url = Uri(
        scheme: 'http',
        host: '127.0.0.1',
        port: int.parse(login.queryParameters['port']!),
        path: path,
        queryParameters: params);
    final request = await client.getUrl(url);
    final response = await request.close();
    await response.drain<void>();
    return response;
  }

  test('accepts only its own callback and exchanges the code with its verifier',
      () async {
    final code = List.filled(43, 'x').join();
    late String challenge;
    final login = BrowserLogin(
      baseUrl: getBaseUrl(),
      open: (url) async {
        expect(url.path, '/api/auth/desktop/login');
        expect(url.queryParameters.keys,
            unorderedEquals(['port', 'state', 'challenge']));
        challenge = url.queryParameters['challenge']!;
        final state = url.queryParameters['state']!;
        expect(
            (await callback(url, {'state': 'other-state', 'code': code}))
                .statusCode,
            HttpStatus.badRequest);
        expect(
            (await callback(url, {'state': state, 'code': code}, path: '/'))
                .statusCode,
            HttpStatus.badRequest);
        expect(exchanges, isEmpty);
        final accepted = await callback(url, {'state': state, 'code': code});
        expect(accepted.statusCode, HttpStatus.ok);
        expect(accepted.headers.value('cache-control'), 'no-store');
        expect(accepted.headers.value('referrer-policy'), 'no-referrer');
        expect((await callback(url, {'state': state, 'code': code})).statusCode,
            HttpStatus.badRequest);
        return true;
      },
    );
    expect(await login.run(), 'app-session');
    final exchange = exchanges.single;
    expect(exchange['code'], code);
    final digest = sha256.convert(ascii.encode(exchange['verifier'] as String));
    expect(base64UrlEncode(digest.bytes).replaceAll('=', ''), challenge);
  });

  test('stops waiting when the app closes the login route', () async {
    final opened = Completer<void>();
    final login = BrowserLogin(
      baseUrl: getBaseUrl(),
      open: (_) async {
        opened.complete();
        return true;
      },
    );
    final pending = login.run();
    await opened.future;
    login.cancel();
    expect(await pending, isNull);
    expect(exchanges, isEmpty);
  });

  test('expires a browser attempt that never redirects back', () async {
    final login = BrowserLogin(
      baseUrl: getBaseUrl(),
      timeout: const Duration(milliseconds: 20),
      open: (_) async => true,
    );
    await expectLater(
        login.run(),
        throwsA(isA<BrowserLoginException>()
            .having((error) => error.message, 'message', contains('超时'))));
    expect(exchanges, isEmpty);
  });

  for (final status in [HttpStatus.badRequest, HttpStatus.methodNotAllowed]) {
    test('无参数 HEAD 返回 $status 时仍打开带完整参数的登录页并完成回调', () async {
      probeStatus = status;
      var launches = 0;
      final login = BrowserLogin(
        baseUrl: getBaseUrl(),
        open: (url) async {
          launches++;
          expect(url.path, '/api/auth/desktop/login');
          expect(url.queryParameters['challenge'], hasLength(43));
          final response = await callback(url, {
            'state': url.queryParameters['state']!,
            'code': List.filled(43, 'x').join(),
          });
          expect(response.statusCode, HttpStatus.ok);
          return true;
        },
      );
      expect(await login.run(), 'app-session');
      expect(launches, 1);
      expect(exchanges, hasLength(1));
    });
  }

  for (final status in [HttpStatus.notFound, HttpStatus.serviceUnavailable]) {
    test('服务明确不可用（$status）时保留登录提示', () async {
      probeStatus = status;
      final login = BrowserLogin(
        baseUrl: getBaseUrl(),
        open: (_) async =>
            fail('unsupported backend should not open a browser'),
      );
      await expectLater(
          login.run(),
          throwsA(isA<BrowserLoginException>()
              .having((error) => error.message, 'message', contains('暂未启用'))));
    });
  }

  test('系统启动浏览器抛出异常时提示检查浏览器设置', () async {
    final login = BrowserLogin(
      baseUrl: getBaseUrl(),
      open: (_) async => throw StateError('launch failed'),
    );
    await expectLater(
        login.run(),
        throwsA(isA<BrowserLoginException>()
            .having((error) => error.message, 'message', contains('默认浏览器'))));
    expect(exchanges, isEmpty);
  });
}
