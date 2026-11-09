import 'package:flutter/services.dart';

abstract interface class SettingsWindowAccess {
  Future<Map<String, dynamic>?> read();
  Future<Map<String, dynamic>?> save(
    Map<String, dynamic> preferences, {
    required String presentation,
    required String operation,
  });
  Future<Map<String, dynamic>?> changeBackupLocation({
    required bool useDefault,
    required String presentation,
    required String operation,
  });
  Future<bool?> changeQuickUnlock(bool enabled, {required String presentation});
  void listen({
    required Future<void> Function() flush,
    required void Function(Object?) changed,
  });
  void stopListening();
}

const settingsWindowChannel = MethodChannel('dev.keeplune/settings-window');

class ChannelSettingsWindowAccess implements SettingsWindowAccess {
  const ChannelSettingsWindowAccess();

  @override
  Future<Map<String, dynamic>?> read() =>
      settingsWindowChannel.invokeMapMethod<String, dynamic>('snapshot');

  @override
  Future<Map<String, dynamic>?> save(
    Map<String, dynamic> preferences, {
    required String presentation,
    required String operation,
  }) => settingsWindowChannel.invokeMapMethod<String, dynamic>(
    'savePreferences',
    {
      'preferences': preferences,
      'presentation': presentation,
      'operation': operation,
    },
  );

  @override
  Future<Map<String, dynamic>?> changeBackupLocation({
    required bool useDefault,
    required String presentation,
    required String operation,
  }) => settingsWindowChannel.invokeMapMethod<String, dynamic>(
    useDefault ? 'useDefaultBackupLocation' : 'chooseBackupLocation',
    {'presentation': presentation, 'operation': operation},
  );

  @override
  Future<bool?> changeQuickUnlock(bool enabled, {required String presentation}) =>
      settingsWindowChannel.invokeMethod<bool>('quickUnlockAction', {
        'action': enabled ? 'enable' : 'disable',
        'presentation': presentation,
      });

  @override
  void listen({
    required Future<void> Function() flush,
    required void Function(Object?) changed,
  }) {
    settingsWindowChannel.setMethodCallHandler((call) async {
      switch (call.method) {
        case 'flush':
          await flush();
        case 'stateChanged':
          changed(call.arguments);
      }
    });
  }

  @override
  void stopListening() => settingsWindowChannel.setMethodCallHandler(null);
}
