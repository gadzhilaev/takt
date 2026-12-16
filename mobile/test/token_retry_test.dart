import 'package:flutter_test/flutter_test.dart';
import 'package:takt_mobile/core/push/token_retry.dart';

void main() {
  test('recovers delayed APNs and a transient FCM failure', () async {
    var count = 0;
    final token = await obtainPushToken(
      active: () => true,
      delay: (_) async {},
      read: () async {
        count++;
        if (count == 1) return null;
        if (count == 2) throw StateError('offline');
        return 'ready';
      },
    );
    expect(token, 'ready');
    expect(count, 3);
  });

  test('ignores a token returned after logout', () async {
    var active = true;
    final token = await obtainPushToken(
      active: () => active,
      read: () async {
        active = false;
        return 'late';
      },
    );
    expect(token, isNull);
  });
}
