import 'dart:convert';

import 'package:flutter/services.dart';

import '../src/rust/api.dart' as core;

abstract interface class PreferenceReader {
  Future<Map<String, dynamic>> read();
}

abstract interface class PreferenceStorage implements PreferenceReader {
  /// Returns the confirmed result of the write workflow.
  Future<Map<String, dynamic>> write(
    Map<String, dynamic> value, {
    required void Function() onCommitted,
    core.BridgePreferenceWriteIdentity? settings,
  });

  Future<core.BridgeSafeSavePolicy> readSavePolicy();
  Future<int> idleLockRemainingMs(int elapsedMs);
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
    this.clearLegacyNavigation,
  });

  final Future<String> Function() directory;
  final PreferenceReader legacy;
  final Future<void> Function()? clearClipboard;
  final Future<void> Function(Map<String, dynamic>)? publish;
  final Future<void> Function()? clearLegacyNavigation;
  late final _presentation = core.BridgePreferencePresentation.create();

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

  Future<T> _request<T>(
    Future<T> Function(
      Future<bool> Function(
        core.BridgePreferenceEffect,
        core.BridgeAppPreferences,
      ),
    )
    execute,
  ) async {
    Object? transportError;
    StackTrace? transportTrace;
    try {
      return await execute((effect, value) async {
        try {
          switch (effect) {
            case core.BridgePreferenceEffect.clearClipboard:
              await clearClipboard!();
            case core.BridgePreferenceEffect.publish:
              await publish!(_transport(value));
            case core.BridgePreferenceEffect.clearLegacyNavigation:
              await clearLegacyNavigation!();
          }
          return true;
        } catch (error, trace) {
          transportError = error;
          transportTrace = trace;
          return false;
        }
      });
    } on core.BridgeReadError {
      if (transportError != null)
        Error.throwWithStackTrace(transportError!, transportTrace!);
      throw PlatformException(code: 'preferences', message: '无法确认应用设置，请重试。');
    }
  }

  @override
  Future<Map<String, dynamic>> read() async {
    final snapshot = await _readSnapshot(
      core.BridgePreferenceReadPurpose.clipboard,
    );
    return snapshot.value;
  }

  Future<({Map<String, dynamic> value, bool confirmed})> readSnapshot() =>
      _readSnapshot(core.BridgePreferenceReadPurpose.startup);

  @override
  Future<core.BridgeSafeSavePolicy> readSavePolicy() async {
    return core.readApplicationSavePolicy(directory: await directory());
  }

  @override
  Future<int> idleLockRemainingMs(int elapsedMs) async {
    final budget = core.idleLockReadBudget();
    Future<int> read() async => core.idleLockRemainingMs(
      directory: await directory(),
      elapsedMs: elapsedMs,
    );
    try {
      return await read().timeout(
        Duration(milliseconds: budget.maxWaitMs),
        onTimeout: () => budget.unavailableRemainingMs,
      );
    } catch (_) {
      return budget.unavailableRemainingMs;
    }
  }

  Future<({Map<String, dynamic> value, bool confirmed})> _readSnapshot(
    core.BridgePreferenceReadPurpose purpose,
  ) => _request((apply) async {
    Object? legacyFailure;
    StackTrace? legacyTrace;
    try {
      final snapshot = await _presentation.read(
        directory: await directory(),
        purpose: purpose,
        legacy: () async {
          try {
            return jsonEncode(await legacy.read());
          } catch (failure, trace) {
            legacyFailure = failure;
            legacyTrace = trace;
            return null;
          }
        },
        apply: apply,
        managesClipboard: clearClipboard != null,
        presentsPreferences: publish != null,
        hasLegacyNavigation: clearLegacyNavigation != null,
      );
      return (value: _transport(snapshot.value), confirmed: snapshot.confirmed);
    } on core.BridgeReadError {
      if (legacyFailure != null)
        Error.throwWithStackTrace(legacyFailure!, legacyTrace!);
      rethrow;
    }
  });

  @override
  Future<Map<String, dynamic>> write(
    Map<String, dynamic> value, {
    required void Function() onCommitted,
    core.BridgePreferenceWriteIdentity? settings,
  }) => _request(
    (apply) async => _transport(
      await _presentation.write(
        directory: await directory(),
        settings: settings,
        committed: onCommitted,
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
        apply: apply,
        managesClipboard: clearClipboard != null,
        presentsPreferences: publish != null,
        hasLegacyNavigation: clearLegacyNavigation != null,
      ),
    ),
  );
}
