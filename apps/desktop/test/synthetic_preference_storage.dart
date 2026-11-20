import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:keeplune/platform/preference_storage.dart';
import 'package:keeplune/src/rust/api.dart' show BridgePreferenceWriteIdentity, BridgeSafeSavePolicy;

/// Test transport for widget fixtures; product persistence is Rust-owned.
class SyntheticPreferenceStorage implements PreferenceStorage {
  const SyntheticPreferenceStorage(this.channel);
  final MethodChannel channel;
  @override
  Future<Map<String, dynamic>> read() async => Map<String, dynamic>.from(
    jsonDecode(await channel.invokeMethod<String>('readPreferences') ?? '{}')
        as Map,
  );
  @override
  Future<BridgeSafeSavePolicy> readSavePolicy() async {
    final preferences = await read();
    return BridgeSafeSavePolicy(
      automaticEnabled: preferences['backupEnabled'] as bool? ?? true,
      retentionLimit: preferences['backupLimit'] as int? ?? 12,
    );
  }

  @override
  Future<int> idleLockRemainingMs(int elapsedMs) async {
    final stored = await read();
    final timeout = Duration(minutes: stored['idleMinutes'] as int? ?? 5).inMilliseconds;
    return (timeout - elapsedMs).clamp(0, timeout).toInt();
  }

  @override
  Future<Map<String, dynamic>> write(
    Map<String, dynamic> value, {
    required void Function() onCommitted,
    BridgePreferenceWriteIdentity? settings,
  }) async {
    final payload = jsonEncode(value);
    if (await channel.invokeMethod<String>('writePreferences', payload) !=
        payload) {
      throw PlatformException(code: 'preferences');
    }
    onCommitted();
    return value;
  }
}
