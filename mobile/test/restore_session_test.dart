import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:takt_mobile/core/api_client.dart';
import 'package:takt_mobile/core/token_storage.dart';
import 'package:takt_mobile/features/auth/data/auth_repository.dart';

class _Tokens extends TokenStorage {
  _Tokens({this.access = 'expired'});
  String? access;
  String? refresh = 'refresh-old';
  @override
  Future<String> readOrCreateDeviceId() async => 'device-1';
  @override
  Future<String?> readAccess() async => access;
  @override
  Future<String?> readRefresh() async => refresh;
  @override
  Future<void> saveTokens({required String access, required String refresh}) async {
    this.access = access;
    this.refresh = refresh;
  }
  @override
  Future<void> clear() async { access = null; refresh = null; }
}

class _Adapter implements HttpClientAdapter {
  _Adapter(this.handle);
  final Future<ResponseBody> Function(RequestOptions) handle;
  bool closed = false;
  @override
  Future<ResponseBody> fetch(RequestOptions options, Stream<Uint8List>? requestStream, Future<void>? cancelFuture) => handle(options);
  @override
  void close({bool force = false}) { closed = true; }
}

ResponseBody _json(String body, int status) => ResponseBody.fromString(
  body, status, headers: {Headers.contentTypeHeader: [Headers.jsonContentType]},
);

void main() {
  test('refresh-only session renews then loads profile with explicit bearer and device headers', () async {
    final tokens = _Tokens(access: null);
    final requests = <RequestOptions>[];
    final adapter = _Adapter((request) async {
      requests.add(request);
      if (request.path.endsWith('/auth/refresh')) return _json('{"access_token":"access-new","refresh_token":"refresh-new"}', 200);
      return _json('{"user":{"id":"u1","email":"a@example.com","name":"A"}}', 200);
    });
    final api = ApiClient(tokens: tokens, baseUrl: 'https://test.invalid')..dio.httpClientAdapter = adapter;
    final profile = await AuthRepository(api: api, tokens: tokens).restoreSession();
    expect(profile, isNotNull);
    expect(adapter.closed, isFalse);
    expect(await api.dio.get<String>('/still-open'), isNotNull);
    expect(tokens.access, 'access-new');
    expect(requests[0].data, {'refresh_token': 'refresh-old'});
    expect(requests[1].headers['Authorization'], 'Bearer access-new');
    expect(requests[1].headers['X-Client-Device-ID'], 'device-1');
  });

  test('503 during refresh preserves session', () async {
    final tokens = _Tokens(access: null);
    final api = ApiClient(tokens: tokens, baseUrl: 'https://test.invalid')
      ..dio.httpClientAdapter = _Adapter((_) async => _json('{"detail":"unavailable"}', 503));
    await expectLater(AuthRepository(api: api, tokens: tokens).restoreSession(), throwsA(isA<DioException>()));
    expect(tokens.access, isNull);
    expect(tokens.refresh, 'refresh-old');
  });

  for (final status in [401, 403]) {
    test('$status during refresh clears matching session and returns null', () async {
      final tokens = _Tokens(access: null);
      final api = ApiClient(tokens: tokens, baseUrl: 'https://test.invalid')
        ..dio.httpClientAdapter = _Adapter((_) async => _json('{"detail":"expired"}', status));
      expect(await AuthRepository(api: api, tokens: tokens).restoreSession(), isNull);
      expect(tokens.access, isNull);
      expect(tokens.refresh, isNull);
    });
  }

  test('session change during successful me response prevents returning stale profile', () async {
    final tokens = _Tokens();
    final adapter = _Adapter((_) async {
      await tokens.saveTokens(access: 'new-access', refresh: 'new-refresh');
      return _json('{"user":{"id":"u1","email":"a@example.com","name":"A"}}', 200);
    });
    final api = ApiClient(tokens: tokens, baseUrl: 'https://test.invalid')..dio.httpClientAdapter = adapter;
    expect(await AuthRepository(api: api, tokens: tokens).restoreSession(), isNull);
    expect(tokens.access, 'new-access');
    expect(adapter.closed, isFalse);
  });

  test('stale unauthorized response does not clear a newer session', () async {
    final tokens = _Tokens();
    final api = ApiClient(tokens: tokens, baseUrl: 'https://test.invalid')
      ..dio.httpClientAdapter = _Adapter((request) async {
        if (request.path.endsWith('/auth/me')) {
          await tokens.saveTokens(access: 'new-access', refresh: 'new-refresh');
          return _json('{"detail":"expired"}', 401);
        }
        fail('refresh must not run for a stale session');
      });
    expect(await AuthRepository(api: api, tokens: tokens).restoreSession(), isNull);
    expect(tokens.access, 'new-access');
    expect(tokens.refresh, 'new-refresh');
  });
}
