import 'dart:convert';

import 'package:flutter/services.dart';

import '../src/rust/api.dart' as core;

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

/// Hosts supply a private directory and a read-only snapshot of the old store.
class RustPreferenceStorage implements PreferenceStorage {
  RustPreferenceStorage({
    required this.directory,
    required this.legacy,
    required this.clearClipboard,
    this.publish,
  });

  final Future<String> Function() directory;
  final PreferenceReader legacy;
  final Future<void> Function() clearClipboard;
  final Future<void> Function(Map<String, dynamic>, bool)? publish;
  Future<void> _pending = Future.value();
  bool _presented = false;
  bool _clearClipboardPending = false;
  bool _clearLegacyNavigationPending = false;

  Future<T> _serialize<T>(Future<T> Function() action) {
    final request = _pending.then((_) => action());
    _pending = request.then<void>((_) {}, onError: (Object _, StackTrace __) {});
    return request;
  }

  Map<String, dynamic> _transport(core.BridgeAppPreferences value) => {
    'appearance': value.appearance,
    'listDensity': value.listDensity,
    'idleMinutes': value.idleMinutes,
    'clipboardSeconds': value.clipboardSeconds,
    'restoreRecentVault': value.restoreRecentVault,
    'restoreNavigation': value.restoreNavigation,
    'backupEnabled': value.backupEnabled,
    'backupLimit': value.backupLimit,
  };

  Future<void> _apply(Map<String, dynamic> value) async {
    if (_clearClipboardPending) {
      await clearClipboard();
      _clearClipboardPending = false;
    }
    if (!_presented) {
      await publish?.call(value, _clearLegacyNavigationPending);
      _clearLegacyNavigationPending = false;
      _presented = true;
    }
  }

  @override
  Future<Map<String, dynamic>> read() => _serialize(() async {
    final path = await directory();
    final value = await core.appPreferences(directory: path) ??
        await core.appPreferences(directory: path, legacy: jsonEncode(await legacy.read()));
    if (value == null) throw PlatformException(code: 'preferences');
    final result = _transport(value);
    await _apply(result);
    return result;
  });

  @override
  Future<Map<String, dynamic>> write(Map<String, dynamic> value) => _serialize(() async {
    final updated = await core.updateAppPreferences(
      directory: await directory(),
      value: core.BridgeAppPreferences(
        appearance: value['appearance'] as String,
        listDensity: value['listDensity'] as String,
        idleMinutes: value['idleMinutes'] as int,
        clipboardSeconds: value['clipboardSeconds'] as int,
        restoreRecentVault: value['restoreRecentVault'] as bool,
        restoreNavigation: value['restoreNavigation'] as bool,
        backupEnabled: value['backupEnabled'] as bool,
        backupLimit: value['backupLimit'] as int,
      ),
    );
    final saved = _transport(updated.value);
    _clearClipboardPending |= updated.clearClipboard;
    _clearLegacyNavigationPending |= updated.clearLegacyNavigation;
    _presented = false;
    await _apply(saved);
    return saved;
  });
}
