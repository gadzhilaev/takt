/// APNs and Firebase Installations can become ready after the permission dialog.
Future<String?> obtainPushToken({
  required Future<String?> Function() read,
  required bool Function() active,
  Future<void> Function(Duration) delay = Future<void>.delayed,
}) async {
  for (final ms in [0, 500, 1000, 2000, 4000]) {
    if (!active()) return null;
    if (ms > 0) await delay(Duration(milliseconds: ms));
    if (!active()) return null;
    try {
      final token = await read().timeout(const Duration(seconds: 8));
      if (!active()) return null;
      if (token != null && token.isNotEmpty) return token;
    } catch (_) {
      if (ms == 4000) rethrow;
    }
  }
  return null;
}
