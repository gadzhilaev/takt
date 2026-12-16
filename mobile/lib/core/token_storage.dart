import 'dart:math';

import 'package:flutter_secure_storage/flutter_secure_storage.dart';

class TokenStorage {
  TokenStorage({FlutterSecureStorage? storage})
    : _storage = storage ?? const FlutterSecureStorage();

  final FlutterSecureStorage _storage;
  int _sessionRevision = 0;
  Future<void> _mutationTail = Future<void>.value();

  int get sessionRevision => _sessionRevision;

  static const _access = 'takt_access';
  static const _refresh = 'takt_refresh';
  static const _deviceId = 'takt_device_id';

  Future<String> readOrCreateDeviceId() async {
    final existing = await _storage.read(key: _deviceId);
    if (existing != null && existing.isNotEmpty) return existing;
    final bytes = List<int>.generate(16, (_) => Random.secure().nextInt(256));
    bytes[6] = (bytes[6] & 0x0f) | 0x40;
    bytes[8] = (bytes[8] & 0x3f) | 0x80;
    final hex = bytes
        .map((value) => value.toRadixString(16).padLeft(2, '0'))
        .join();
    final id =
        '${hex.substring(0, 8)}-${hex.substring(8, 12)}-${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
    await _storage.write(key: _deviceId, value: id);
    return id;
  }

  Future<void> saveTokens({
    required String access,
    required String refresh,
  }) async {
    _sessionRevision++;
    await _enqueueMutation(() async {
      await _storage.write(key: _access, value: access);
      await _storage.write(key: _refresh, value: refresh);
    });
  }

  Future<String?> readAccess() async {
    await _waitForMutations();
    return _storage.read(key: _access);
  }

  Future<String?> readRefresh() async {
    await _waitForMutations();
    return _storage.read(key: _refresh);
  }

  Future<void> clear() async {
    _sessionRevision++;
    await _enqueueMutation(() async {
      await _storage.delete(key: _access);
      await _storage.delete(key: _refresh);
    });
  }

  Future<void> _enqueueMutation(Future<void> Function() mutation) {
    final operation = _mutationTail.then((_) => mutation());
    _mutationTail = operation.catchError((Object _) {});
    return operation;
  }

  Future<void> _waitForMutations() async {
    while (true) {
      final tail = _mutationTail;
      await tail;
      if (identical(tail, _mutationTail)) return;
    }
  }
}
