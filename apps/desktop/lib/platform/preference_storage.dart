import 'dart:convert';

import 'package:flutter/services.dart';

abstract interface class PreferenceStorage {
  Future<Map<String, dynamic>> read();
  Future<Map<String, dynamic>> write(Map<String, dynamic> value);
}

Future<T> _requirePreferenceStorage<T>(
  String method,
  Future<T> Function() invoke,
) async {
  try {
    return await invoke();
  } on MissingPluginException {
    // TODO: Register persistent settings storage when bringing up a new host.
    throw UnimplementedError('Preference storage method $method is not registered');
  }
}

class ChannelPreferenceStorage implements PreferenceStorage {
  const ChannelPreferenceStorage(this.channel);
  final MethodChannel channel;
  @override
  Future<Map<String, dynamic>> read() async {
    final value = await _requirePreferenceStorage(
      'preferences',
      () => channel.invokeMapMethod<String, dynamic>('preferences'),
    );
    if (value == null) {
      throw PlatformException(code: 'preferences', message: '无法读取应用设置。');
    }
    return value;
  }
  @override
  Future<Map<String, dynamic>> write(Map<String, dynamic> value) async {
    final saved = await _requirePreferenceStorage(
      'setPreferences',
      () => channel.invokeMapMethod<String, dynamic>('setPreferences', value),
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
    final payload = await _requirePreferenceStorage(
      readMethod,
      () => channel.invokeMethod<String>(readMethod),
    );
    if (payload == null) return {};
    final decoded = jsonDecode(payload);
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('Invalid preferences');
    }
    return decoded;
  }

  @override
  Future<Map<String, dynamic>> write(Map<String, dynamic> value) async {
    final payload = jsonEncode(value);
    final saved = await _requirePreferenceStorage(
      writeMethod,
      () => channel.invokeMethod<Object>(writeMethod, payload),
    );
    if (saved != payload) {
      throw PlatformException(
        code: 'preferences',
        message: '无法确认设置是否已保存，请重试。',
      );
    }
    return value;
  }
}
