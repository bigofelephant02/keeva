import 'dart:convert';

import 'package:flutter/services.dart';

abstract interface class PreferenceReader {
  Future<Map<String, dynamic>> read();
}

abstract interface class PreferenceStorage implements PreferenceReader {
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

class ChannelPreferenceReader implements PreferenceReader {
  const ChannelPreferenceReader(this.channel);
  final MethodChannel channel;

  @override
  Future<Map<String, dynamic>> read() async {
    const method = 'preferences';
    final reply = await _requirePreferenceStorage(
      method,
      () => channel.invokeMethod<Object>(method),
    );
    if (reply is! Map || reply.keys.any((key) => key is! String)) {
      throw PlatformException(code: 'preferences', message: '无法读取应用设置。');
    }
    return Map<String, dynamic>.from(reply);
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
      () => channel.invokeMethod<Object>(readMethod),
    );
    if (payload == null) return {};
    if (payload is! String) throw const FormatException('Invalid preference storage response');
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
