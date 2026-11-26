import 'package:flutter/services.dart';

import 'capabilities.dart';

/// System-owned transient content transport; no vault/session business rules.
abstract interface class SensitiveClipboard {
  Future<bool> copy(
    String value, {
    int? lifetimeSeconds,
    int? notBeforeUnixSeconds,
    int? notAfterUnixSeconds,
  });
  Future<void> clearOwned();
}

/// Clipboard authority that must survive a delayed field read.
abstract interface class GuardedSensitiveClipboard
    implements SensitiveClipboard {
  Future<T?> withCopyAuthority<T extends Object>(
    Future<T> Function(bool Function() authorityIsCurrent) copy,
  );
}

void requireClipboardWithdrawal(Object? reply) {
  if (reply != true) {
    throw PlatformException(
      code: 'clipboard_clear_unconfirmed',
      message: '无法确认剪贴板内容已清除。',
    );
  }
}

/// Opens an entry's address. Rust validates the entry and reads the address;
/// the platform only runs the openUrl capability (effect instruction).
abstract interface class EntryWebsiteLauncher {
  /// Returns null when opened, otherwise Rust's failure reason.
  Future<String?> open({
    required int host,
    required int handle,
    required int epoch,
    required String entryId,
    required int revision,
  });
}

class EffectWebsiteLauncher implements EntryWebsiteLauncher {
  const EffectWebsiteLauncher(this.effects);
  final EffectExecutor effects;
  @override
  Future<String?> open({
    required int host,
    required int handle,
    required int epoch,
    required String entryId,
    required int revision,
  }) async {
    final step = await effects.submit('openEntryWebsite', {
      'host': host,
      'session': handle,
      'epoch': epoch,
      'id': entryId,
      'revision': revision,
    });
    final value = step['value'];
    if (value is Map && value['opened'] == true) return null;
    final failure = value is Map ? value['failure'] : null;
    return failure is String ? failure : 'launchFailed';
  }
}
