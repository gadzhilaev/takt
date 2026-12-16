import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

import 'config.dart';
import 'token_storage.dart';

class ApiClient {
  ApiClient({required this.tokens, String? baseUrl, Dio? refreshDio})
    : dio = Dio(
        BaseOptions(
          baseUrl: baseUrl ?? AppConfig.apiBase,
          // Симулятор/Wi‑Fi иногда долго устанавливает TLS до prod.
          connectTimeout: const Duration(seconds: 25),
          receiveTimeout: const Duration(seconds: 30),
          headers: {
            'Content-Type': 'application/json',
            'Accept': 'application/json',
          },
        ),
      ),
      _refreshDio =
          refreshDio ??
          Dio(BaseOptions(baseUrl: baseUrl ?? AppConfig.apiBase)) {
    dio.interceptors.add(
      InterceptorsWrapper(
        onRequest: (options, handler) async {
          final revision = options.extra['sessionRevision'] as int? ??
              tokens.sessionRevision;
          options.headers['X-Client-Platform'] =
              defaultTargetPlatform == TargetPlatform.iOS ? 'ios' : 'android';
          options.headers['X-Client-Device-ID'] = await tokens
              .readOrCreateDeviceId();
          final access = await tokens.readAccess();
          if (revision != tokens.sessionRevision) {
            handler.reject(DioException(
              requestOptions: options,
              type: DioExceptionType.cancel,
              message: 'Сессия изменилась',
            ));
            return;
          }
          options.extra['sessionRevision'] = revision;
          if (access != null && access.isNotEmpty) {
            options.extra['sessionAccess'] = access;
            options.headers['Authorization'] = 'Bearer $access';
          }
          handler.next(options);
        },
        onError: (error, handler) async {
          if (error.response?.statusCode == 401 &&
              error.requestOptions.extra['retried'] != true) {
            final req = error.requestOptions;
            final requestRevision = req.extra['sessionRevision'] as int?;
            final requestAccess = req.extra['sessionAccess'] as String?;
            if (requestRevision == null ||
                requestAccess == null ||
                requestRevision != tokens.sessionRevision) {
              handler.next(error);
              return;
            }
            final refreshed = await _tryRefresh(requestRevision, requestAccess);
            if (refreshed) {
              final refreshedRevision = requestRevision + 1;
              if (refreshedRevision != tokens.sessionRevision) {
                handler.next(error);
                return;
              }
              req.extra['retried'] = true;
              if (req.data is FormData) {
                req.data = (req.data as FormData).clone();
              }
              final access = await tokens.readAccess();
              if (refreshedRevision != tokens.sessionRevision ||
                  access == null) {
                handler.next(error);
                return;
              }
              req.extra['sessionRevision'] = refreshedRevision;
              req.extra['sessionAccess'] = access;
              req.headers['Authorization'] = 'Bearer $access';
              try {
                final clone = await dio.fetch(req);
                return handler.resolve(clone);
              } catch (_) {
                /* fall through */
              }
            }
          }
          handler.next(error);
        },
      ),
    );
  }

  final TokenStorage tokens;
  final Dio dio;
  final Dio _refreshDio;
  Future<bool>? _refreshInFlight;

  Future<bool> _tryRefresh(int revision, String access) {
    if (revision != tokens.sessionRevision) return Future.value(false);
    final existing = _refreshInFlight;
    if (existing != null) return existing;
    final future = _doRefresh(revision, access);
    _refreshInFlight = future;
    return future.whenComplete(() {
      if (identical(_refreshInFlight, future)) {
        _refreshInFlight = null;
      }
    });
  }

  Future<bool> _doRefresh(int revision, String expectedAccess) async {
    try {
      final refresh = await tokens.readRefresh();
      final currentAccess = await tokens.readAccess();
      if (revision != tokens.sessionRevision ||
          currentAccess != expectedAccess ||
          refresh == null ||
          refresh.isEmpty) {
        return false;
      }
      final res = await _refreshDio.post<Map<String, dynamic>>(
        '/api/v1/auth/refresh',
        data: {'refresh_token': refresh},
      );
      final data = res.data;
      if (data == null) return false;
      final refreshedAccess = data['access_token'] as String?;
      final nextRefresh = data['refresh_token'] as String?;
      if (refreshedAccess == null || nextRefresh == null) return false;
      final accessAfterResponse = await tokens.readAccess();
      if (revision != tokens.sessionRevision ||
          accessAfterResponse != expectedAccess) {
        return false;
      }
      await tokens.saveTokens(access: refreshedAccess, refresh: nextRefresh);
      return true;
    } on DioException catch (e) {
      // Only drop the session when the server rejects the refresh token.
      // Network blips during deploy must not wipe a valid login.
      final code = e.response?.statusCode;
      final currentAccess = await tokens.readAccess();
      if ((code == 401 || code == 403) &&
          revision == tokens.sessionRevision &&
          currentAccess == expectedAccess) {
        await tokens.clear();
      }
      return false;
    } catch (_) {
      return false;
    }
  }

  static String _localize(String raw) {
    final msg = raw.trim();
    if (msg.isEmpty) return msg;
    final lower = msg.toLowerCase();
    if (lower.contains('invalid email') ||
        lower.contains('not a valid email')) {
      return 'Введите корректный email';
    }
    if (lower.contains('at least 8') ||
        lower.contains('string should have at least')) {
      return 'Пароль не короче 8 символов';
    }
    if (lower.contains('field required') || lower == 'required') {
      return 'Заполните обязательные поля';
    }
    if (RegExp(r'^[a-z][a-z0-9_]+$', caseSensitive: false).hasMatch(msg)) {
      return 'Ошибка запроса';
    }
    return msg;
  }

  /// Текст ошибки с сервера; английские validation-фразы переводим.
  String messageFromError(Object error) {
    if (error is MissingPluginException) {
      return 'Плагин не подключён. Полностью перезапустите приложение (stop + flutter run).';
    }
    if (error is DioException) {
      final data = error.response?.data;
      if (data is Map) {
        final detail = data['detail'];
        if (detail is Map) {
          final err = detail['error'];
          if (err is Map) {
            final message = err['message'];
            if (message is String && message.trim().isNotEmpty) {
              return _localize(message);
            }
          }
          final nested = detail['message'];
          if (nested is String && nested.trim().isNotEmpty) {
            return _localize(nested);
          }
        }
        if (detail is String && detail.trim().isNotEmpty) {
          return _localize(detail);
        }
        if (detail is List && detail.isNotEmpty) {
          final first = detail.first;
          if (first is Map) {
            final msg = first['msg'];
            if (msg is String && msg.trim().isNotEmpty) return _localize(msg);
          }
        }
        final top = data['error'];
        if (top is Map) {
          final message = top['message'];
          if (message is String && message.trim().isNotEmpty) {
            return _localize(message);
          }
        }
        if (top is String && top.trim().isNotEmpty) return _localize(top);
      }
      if (error.type == DioExceptionType.connectionError ||
          error.type == DioExceptionType.connectionTimeout) {
        return 'Нет соединения с сервером';
      }
      final code = error.response?.statusCode;
      return code != null ? 'Ошибка $code' : 'Ошибка сети';
    }
    return _localize(error.toString());
  }
}
