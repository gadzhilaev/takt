import '../../../core/api_client.dart';
import '../../../shared/models/models.dart';

class NotificationsRepository {
  NotificationsRepository(this._api);
  final ApiClient _api;

  Future<List<AppNotification>> list({
    bool unreadOnly = false,
    int pageSize = 50,
  }) async {
    final res = await _api.dio.get<Map<String, dynamic>>(
      '/api/v1/notifications',
      queryParameters: {
        'unread_only': unreadOnly,
        'page_size': pageSize.clamp(1, 100),
      },
    );
    return (res.data?['items'] as List<dynamic>? ?? [])
        .map((e) => AppNotification.fromJson(e as Map<String, dynamic>))
        .toList();
  }

  Future<void> markRead(String id) async {
    await _api.dio.post('/api/v1/notifications/$id/read');
  }

  Future<void> markAllRead() async {
    await _api.dio.post('/api/v1/notifications/read-all');
  }

  Future<void> registerDeviceToken({
    required String token,
    required String platform,
  }) async {
    final response = await _api.dio.post<Map<String, dynamic>>(
      '/api/v1/notifications/device-token',
      data: {
        'token': token,
        'platform': platform,
        'explicit_opt_in': true,
      },
    );
    if (response.data?['ok'] != true || response.data?['fcm_configured'] != true) {
      throw StateError('Сервер не подтвердил подключение FCM');
    }
  }

  Future<void> unregisterDeviceToken({
    required String token,
    required String platform,
  }) async {
    await _api.dio.delete(
      '/api/v1/notifications/device-token',
      data: {'token': token, 'platform': platform},
    );
  }
}
