import 'package:flutter/services.dart';

import '../application/platform_error_text.dart';
import '../application/picker_prompts.dart';

abstract interface class SettingsWindowAccess {
  Future<Map<String, dynamic>> read();
  Future<Map<String, dynamic>> save(
    Map<String, dynamic> preferences, {
    required String presentation,
    required String operation,
  });
  Future<Map<String, dynamic>?> chooseBackupLocation({
    required String presentation,
    required String operation,
  });
  Future<Map<String, dynamic>> useDefaultBackupLocation({
    required String presentation,
    required String operation,
  });
  Future<bool> changeQuickUnlock(bool enabled, {required String presentation});
  void listen({
    required Future<void> Function() flush,
    required void Function(Object?) changed,
  });
  void stopListening();
}

const settingsWindowChannel = CopyingMethodChannel(
  'dev.keeplune/settings-window',
);

class ChannelSettingsWindowAccess implements SettingsWindowAccess {
  const ChannelSettingsWindowAccess();

  Future<T?> _invoke<T>(
    String method, [
    Map<String, Object?>? arguments,
  ]) async {
    try {
      return await settingsWindowChannel.invokeMethod<T>(method, arguments);
    } on MissingPluginException {
      // TODO: Register settings capabilities on hosts with a separate window.
      throw UnimplementedError(
        'Settings window method $method is not registered',
      );
    }
  }

  Future<Map<String, dynamic>?> _snapshot(
    String method, [
    Map<String, Object?>? arguments,
  ]) async {
    final raw = await _invoke<Object>(method, arguments);
    if (raw == null) return null;
    if (raw is! Map || raw.keys.any((key) => key is! String)) {
      throw const FormatException('Invalid settings window response');
    }
    return Map<String, dynamic>.from(raw);
  }

  Future<Map<String, dynamic>> _requiredSnapshot(
    String method, [
    Map<String, Object?>? arguments,
  ]) async {
    final snapshot = await _snapshot(method, arguments);
    if (snapshot == null) {
      throw const FormatException('Missing settings window response');
    }
    return snapshot;
  }

  @override
  Future<Map<String, dynamic>> read() => _requiredSnapshot('snapshot');

  @override
  Future<Map<String, dynamic>> save(
    Map<String, dynamic> preferences, {
    required String presentation,
    required String operation,
  }) => _requiredSnapshot('savePreferences', {
    'preferences': preferences,
    'presentation': presentation,
    'operation': operation,
  });

  @override
  Future<Map<String, dynamic>?> chooseBackupLocation({
    required String presentation,
    required String operation,
  }) => _snapshot('chooseBackupLocation', {
    'presentation': presentation,
    'operation': operation,
    'prompt': PickerPrompts.backupFolder,
  });

  @override
  Future<Map<String, dynamic>> useDefaultBackupLocation({
    required String presentation,
    required String operation,
  }) => _requiredSnapshot('useDefaultBackupLocation', {
    'presentation': presentation,
    'operation': operation,
  });

  @override
  Future<bool> changeQuickUnlock(
    bool enabled, {
    required String presentation,
  }) async {
    final raw = await _invoke<Object>('quickUnlockAction', {
      'action': enabled ? 'enable' : 'disable',
      'presentation': presentation,
    });
    if (raw is bool) return raw;
    throw const FormatException('Invalid quick unlock response');
  }

  @override
  void listen({
    required Future<void> Function() flush,
    required void Function(Object?) changed,
  }) {
    settingsWindowChannel.setMethodCallHandler((call) async {
      switch (call.method) {
        case 'flush':
          await flush();
          return true;
        case 'stateChanged':
          changed(call.arguments);
          return null;
        default:
          throw MissingPluginException(
            'Unknown settings window event ${call.method}',
          );
      }
    });
  }

  @override
  void stopListening() => settingsWindowChannel.setMethodCallHandler(null);
}
