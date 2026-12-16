import 'dart:async';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:takt_mobile/core/api_client.dart';
import 'package:takt_mobile/core/token_storage.dart';

class _MemoryTokens extends TokenStorage {
  _MemoryTokens() : super();

  String? access = 'old-access';
  String? refresh = 'old-refresh';

  @override
  Future<String> readOrCreateDeviceId() async => 'device';

  @override
  Future<String?> readAccess() async => access;

  @override
  Future<String?> readRefresh() async => refresh;

  @override
  Future<void> saveTokens({
    required String access,
    required String refresh,
  }) async {
    this.access = access;
    this.refresh = refresh;
    // Keep the same invalidation contract as TokenStorage.
    invalidateForTest();
  }

  @override
  Future<void> clear() async {
    access = null;
    refresh = null;
    invalidateForTest();
  }

  void invalidateForTest() => testRevision++;

  int testRevision = 0;

  @override
  int get sessionRevision => testRevision;
}

class _Adapter implements HttpClientAdapter {
  _Adapter(this.onFetch);

  final Future<ResponseBody> Function(RequestOptions) onFetch;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) => onFetch(options);

  @override
  void close({bool force = false}) {}
}

void main() {
  test('обновлённая исходная сессия повторяет запрос один раз', () async {
    final tokens = _MemoryTokens();
    var protectedRequests = 0;
    final apiDio = Dio(BaseOptions(baseUrl: 'https://test.invalid'))
      ..httpClientAdapter = _Adapter((options) async {
        protectedRequests++;
        return ResponseBody.fromString(
          protectedRequests == 1 ? '{"detail":"expired"}' : '{"ok":true}',
          protectedRequests == 1 ? 401 : 200,
          headers: {
            Headers.contentTypeHeader: [Headers.jsonContentType],
          },
        );
      });
    final refreshDio = Dio(BaseOptions(baseUrl: 'https://test.invalid'))
      ..httpClientAdapter = _Adapter(
        (options) async => ResponseBody.fromString(
          '{"access_token":"refreshed-access","refresh_token":"rotated-refresh"}',
          200,
          headers: {
            Headers.contentTypeHeader: [Headers.jsonContentType],
          },
        ),
      );
    final client = ApiClient(
      tokens: tokens,
      baseUrl: 'https://test.invalid',
      refreshDio: refreshDio,
    )..dio.httpClientAdapter = apiDio.httpClientAdapter;

    final response = await client.dio.get<Map<String, dynamic>>('/protected');

    expect(response.data, {'ok': true});
    expect(tokens.access, 'refreshed-access');
    expect(protectedRequests, 2);
  });

  test(
    'старый 401 не обновляет и не повторяет запрос после смены сессии',
    () async {
      final tokens = _MemoryTokens();
      final refreshStarted = Completer<void>();
      final releaseRefresh = Completer<void>();
      var protectedRequests = 0;
      final apiDio = Dio(BaseOptions(baseUrl: 'https://test.invalid'))
        ..httpClientAdapter = _Adapter((options) async {
          protectedRequests++;
          return ResponseBody.fromString('{"detail":"expired"}', 401);
        });
      final refreshDio = Dio(BaseOptions(baseUrl: 'https://test.invalid'))
        ..httpClientAdapter = _Adapter((options) async {
          refreshStarted.complete();
          await releaseRefresh.future;
          return ResponseBody.fromString(
            '{"access_token":"refreshed-old","refresh_token":"rotated-old"}',
            200,
            headers: {
              Headers.contentTypeHeader: [Headers.jsonContentType],
            },
          );
        });
      final client =
          ApiClient(
              tokens: tokens,
              baseUrl: 'https://test.invalid',
              refreshDio: refreshDio,
            )
            ..dio.options.baseUrl = 'https://test.invalid'
            ..dio.httpClientAdapter = apiDio.httpClientAdapter;

      final request = client.dio.get<void>('/protected');
      await refreshStarted.future;
      await tokens.saveTokens(
        access: 'new-account-access',
        refresh: 'new-account-refresh',
      );
      releaseRefresh.complete();
      await expectLater(request, throwsA(isA<DioException>()));

      expect(tokens.access, 'new-account-access');
      expect(tokens.refresh, 'new-account-refresh');
      expect(protectedRequests, 1);
    },
  );
}
