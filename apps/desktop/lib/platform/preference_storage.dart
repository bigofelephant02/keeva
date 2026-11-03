import 'package:flutter/services.dart';

abstract interface class PreferenceStorage {
  Future<Map<String, dynamic>> read();
  Future<Map<String, dynamic>> write(Map<String, dynamic> value);
}

class ChannelPreferenceStorage implements PreferenceStorage {
  const ChannelPreferenceStorage(this.channel);
  final MethodChannel channel;
  @override
  Future<Map<String, dynamic>> read() async =>
      await channel.invokeMapMethod<String, dynamic>('preferences') ?? {};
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
