import 'dart:convert';

import 'package:flutter/services.dart';

abstract interface class PreferenceStorage {
  Future<Map<String, dynamic>> read();
  Future<Map<String, dynamic>> write(Map<String, dynamic> value);
}

class ChannelPreferenceStorage implements PreferenceStorage {
  const ChannelPreferenceStorage(this.channel);
  final MethodChannel channel;
  @override
  Future<Map<String, dynamic>> read() async {
    final value = await channel.invokeMapMethod<String, dynamic>('preferences');
    if (value == null) {
      throw PlatformException(code: 'preferences', message: '无法读取应用设置。');
    }
    return value;
  }
  @override
  Future<Map<String, dynamic>> write(Map<String, dynamic> value) async {
    final saved = await channel.invokeMapMethod<String, dynamic>(
      'setPreferences',
      value,
    );
    if (saved == null)
      throw PlatformException(code: 'preferences', message: '无法保存设置，请重试。');
    return saved;
  }
}

/// For hosts that supply private, atomic storage for an opaque payload.
class JsonPreferenceStorage implements PreferenceStorage {
  const JsonPreferenceStorage(
    this.channel, {
    this.readMethod = 'readPreferences',
    this.writeMethod = 'writePreferences',
  });

  final MethodChannel channel;
  final String readMethod, writeMethod;

  @override
  Future<Map<String, dynamic>> read() async {
    final payload = await channel.invokeMethod<String>(readMethod);
    if (payload == null) return {};
    final decoded = jsonDecode(payload);
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('Invalid preferences');
    }
    return decoded;
  }

  @override
  Future<Map<String, dynamic>> write(Map<String, dynamic> value) async {
    await channel.invokeMethod<void>(writeMethod, jsonEncode(value));
    return value;
  }
}
