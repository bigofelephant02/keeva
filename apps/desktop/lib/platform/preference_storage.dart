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
    throw UnimplementedError(
      'Preference storage method $method is not registered',
    );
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

/// Read-only snapshots used to migrate legacy host preferences into Rust.
class JsonPreferenceReader implements PreferenceReader {
  const JsonPreferenceReader(
    this.channel, {
    this.readMethod = 'readPreferences',
  });

  final MethodChannel channel;
  final String readMethod;

  @override
  Future<Map<String, dynamic>> read() async {
    final payload = await _requirePreferenceStorage(
      readMethod,
      () => channel.invokeMethod<Object>(readMethod),
    );
    if (payload == null) return {};
    if (payload is! String)
      throw const FormatException('Invalid preference storage response');
    final decoded = jsonDecode(payload);
    if (decoded is! Map<String, dynamic>) {
      throw const FormatException('Invalid preferences');
    }
    return decoded;
  }
}

/// Hosts supply a private directory and a read-only snapshot of the old store.
class RustPreferenceStorage implements PreferenceStorage {
  RustPreferenceStorage({
    required this.directory,
    required this.legacy,
    this.clearClipboard,
    this.publish,
  });

  final Future<String> Function() directory;
  final PreferenceReader legacy;
  final Future<void> Function()? clearClipboard;
  final Future<void> Function(Map<String, dynamic>, bool)? publish;
  Future<void> _pending = Future.value();
  late final _presentation = core.BridgePreferencePresentation.create();

  Future<T> _serialize<T>(Future<T> Function() action) {
    final request = _pending.then((_) => action());
    _pending = request.then<void>(
      (_) {},
      onError: (Object _, StackTrace __) {},
    );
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
    while (true) {
      final effect = _presentation.next();
      if (effect == null) return;
      switch (effect) {
        case core.BridgePreferenceEffect.clearClipboard:
          await clearClipboard?.call();
        case core.BridgePreferenceEffect.publish:
          await publish?.call(value, false);
        case core.BridgePreferenceEffect.publishAndClearLegacyNavigation:
          await publish?.call(value, true);
      }
      _presentation.acknowledge(effect: effect);
    }
  }

  @override
  Future<Map<String, dynamic>> read() => _serialize(() async {
    final path = await directory();
    final value =
        await core.appPreferences(directory: path) ??
        await core.appPreferences(
          directory: path,
          legacy: jsonEncode(await legacy.read()),
        );
    if (value == null) throw PlatformException(code: 'preferences');
    final result = _transport(value);
    await _apply(result);
    return result;
  });

  @override
  Future<Map<String, dynamic>> write(Map<String, dynamic> value) =>
      _serialize(() async {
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
        _presentation.schedule(update: updated);
        await _apply(saved);
        return saved;
      });
}
