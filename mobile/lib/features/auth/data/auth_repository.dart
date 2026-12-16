import 'package:dio/dio.dart';
import 'package:flutter/foundation.dart';

import '../../../core/api_client.dart';
import '../../../core/token_storage.dart';
import '../../../shared/models/models.dart';

class AuthRepository {
  AuthRepository({required this.api, required this.tokens});

  final ApiClient api;
  final TokenStorage tokens;

  Future<UserProfile?> restoreSession() async {
    final initialAccess = await tokens.readAccess();
    final initialRefresh = await tokens.readRefresh();
    if (_empty(initialAccess) && _empty(initialRefresh)) return null;

    final deviceId = await tokens.readOrCreateDeviceId();
    final restoreDio = Dio(
      BaseOptions(
        baseUrl: api.dio.options.baseUrl,
        connectTimeout: const Duration(seconds: 25),
        receiveTimeout: const Duration(seconds: 30),
        sendTimeout: const Duration(seconds: 30),
        headers: {
          'Content-Type': 'application/json',
          'Accept': 'application/json',
          'X-Client-Platform': defaultTargetPlatform == TargetPlatform.iOS ? 'ios' : 'android',
          'X-Client-Device-ID': deviceId,
        },
      ),
    )..httpClientAdapter = api.dio.httpClientAdapter;

    var access = initialAccess;
    var refresh = initialRefresh;
    if (_empty(access)) {
      final renewed = await _refreshSession(restoreDio, access, refresh);
      if (renewed == null) return null;
      access = renewed.$1;
      refresh = renewed.$2;
    }

    for (var attempt = 0; attempt < 2; attempt++) {
      try {
        final response = await restoreDio.get<Map<String, dynamic>>(
          '/api/v1/auth/me',
          options: Options(headers: {'Authorization': 'Bearer $access'}),
        );
        if (!await _samePair(access, refresh)) return null;
        final user = UserProfile.fromJson(response.data!['user'] as Map<String, dynamic>);
        return user;
      } on DioException catch (error) {
        if (error.response?.statusCode != 401) rethrow;
        if (attempt != 0 || _empty(refresh) || !await _samePair(access, refresh)) {
          if (await _samePair(access, refresh)) await tokens.clear();
          return null;
        }
        final renewed = await _refreshSession(restoreDio, access, refresh);
        if (renewed == null) return null;
        access = renewed.$1;
        refresh = renewed.$2;
      }
    }
    return null;
  }

  bool _empty(String? value) => value == null || value.isEmpty;

  Future<(String, String)?> _refreshSession(Dio dio, String? oldAccess, String? oldRefresh) async {
    if (_empty(oldRefresh)) return null;
    late final Response<Map<String, dynamic>> response;
    try {
      response = await dio.post<Map<String, dynamic>>(
        '/api/v1/auth/refresh',
        data: {'refresh_token': oldRefresh},
      );
    } on DioException catch (error) {
      if (error.response?.statusCode == 401 || error.response?.statusCode == 403) {
        if (await _samePair(oldAccess, oldRefresh)) await tokens.clear();
        return null;
      }
      rethrow;
    }
    final data = response.data;
    final access = data?['access_token'] as String?;
    final refresh = data?['refresh_token'] as String?;
    if (_empty(access) || _empty(refresh)) return null;
    if (!await _samePair(oldAccess, oldRefresh)) return null;
    await tokens.saveTokens(access: access!, refresh: refresh!);
    return (access, refresh);
  }

  Future<bool> _samePair(String? access, String? refresh) async =>
      await tokens.readAccess() == access && await tokens.readRefresh() == refresh;

  Future<UserProfile> login({required String email, required String password}) async {
    final res = await api.dio.post<Map<String, dynamic>>(
      '/api/v1/auth/login',
      data: {'email': email.trim(), 'password': password},
    );
    await _persistTokens(res.data!);
    return UserProfile.fromJson(res.data!['user'] as Map<String, dynamic>);
  }

  Future<void> sendRegisterCode({
    required String name,
    required String email,
    required String password,
    required String passwordConfirm,
  }) async {
    await api.dio.post(
      '/api/v1/auth/register/send-code',
      data: {
        'name': name.trim(),
        'email': email.trim(),
        'password': password,
        'password_confirm': passwordConfirm,
      },
    );
  }

  Future<UserProfile> confirmRegister({
    required String email,
    required String code,
  }) async {
    final res = await api.dio.post<Map<String, dynamic>>(
      '/api/v1/auth/register/confirm',
      data: {'email': email.trim(), 'code': code.trim()},
    );
    await _persistTokens(res.data!);
    return UserProfile.fromJson(res.data!['user'] as Map<String, dynamic>);
  }

  Future<void> deleteAccount() async {
    await api.dio.delete('/api/v1/users/me');
    await tokens.clear();
  }

  Future<void> logout() async {
    try {
      await api.dio.post(
        '/api/v1/auth/logout',
        data: {'refresh_token': await tokens.readRefresh()},
      );
    } on DioException {
      /* ignore network on logout */
    }
    await tokens.clear();
  }

  Future<void> sendChangePasswordCode({
    required String currentPassword,
    required String newPassword,
    required String newPasswordConfirm,
  }) async {
    await api.dio.post(
      '/api/v1/auth/change-password/send-code',
      data: {
        'current_password': currentPassword,
        'new_password': newPassword,
        'new_password_confirm': newPasswordConfirm,
      },
    );
  }

  Future<void> confirmChangePassword({required String code}) async {
    await api.dio.post(
      '/api/v1/auth/change-password/confirm',
      data: {'code': code.trim()},
    );
    await tokens.clear();
  }

  Future<String?> sendForgotPasswordCode({required String email}) async {
    final res = await api.dio.post<Map<String, dynamic>>(
      '/api/v1/auth/forgot-password/send-code',
      data: {'email': email.trim()},
    );
    final message = res.data?['message'];
    return message is String && message.trim().isNotEmpty ? message.trim() : null;
  }

  Future<String?> confirmForgotPassword({
    required String email,
    required String code,
    required String newPassword,
    required String newPasswordConfirm,
  }) async {
    final res = await api.dio.post<Map<String, dynamic>>(
      '/api/v1/auth/forgot-password/confirm',
      data: {
        'email': email.trim(),
        'code': code.trim(),
        'new_password': newPassword,
        'new_password_confirm': newPasswordConfirm,
      },
    );
    final message = res.data?['message'];
    return message is String && message.trim().isNotEmpty ? message.trim() : null;
  }

  Future<void> _persistTokens(Map<String, dynamic> data) async {
    final access = data['access_token'] as String?;
    final refresh = data['refresh_token'] as String?;
    if (access == null || refresh == null) {
      throw StateError('Сервер не вернул токены для мобильного клиента');
    }
    await tokens.saveTokens(access: access, refresh: refresh);
  }
}
