import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:keeplune/platform/preference_storage.dart';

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
  Future<Map<String, dynamic>> write(Map<String, dynamic> value) async {
    final payload = jsonEncode(value);
    if (await channel.invokeMethod<String>('writePreferences', payload) !=
        payload) {
      throw PlatformException(code: 'preferences');
    }
    return value;
  }
}
