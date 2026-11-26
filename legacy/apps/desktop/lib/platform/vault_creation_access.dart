import 'package:flutter/services.dart';

import '../src/rust/api.dart' show BridgeCreationGrantSource;
export '../src/rust/api.dart' show BridgeCreationGrantSource;

import '../application/picker_prompts.dart';
import 'contracts.dart' show VaultLocation;

typedef VaultCreationScope = ({
  int host,
  int registration,
  String? selection,
  String ticket,
});

bool _positive(Object? value) =>
    value is int && value > 0 && value <= 0x7fffffffffffffff;

VaultCreationScope? _decodeScope(Object? raw) {
  if (raw == null) return null;
  if (raw is! Map) throw _invalidScope();
  final host = raw['host'], registration = raw['registration'];
  final selection = raw['selection'], ticket = raw['ticket'];
  if (!_positive(host) ||
      !_positive(registration) ||
      (selection != null && selection is! String) ||
      ticket is! String ||
      ticket.isEmpty) {
    throw _invalidScope();
  }
  return (
    host: host as int,
    registration: registration as int,
    selection: selection as String?,
    ticket: ticket,
  );
}

PlatformException _invalidScope() =>
    PlatformException(code: 'core_1', message: '无法确认新建密码库的文件授权，请重新选择位置');

const vaultCreatedNotOpenedCode = 'created_not_opened';
const creationRetirementUnconfirmedCode = 'creation_retirement_unconfirmed';

VaultCreationAccess requireVaultCreationAccess(VaultCreationAccess? access) {
  if (access != null) return access;
  // TODO: Implement create-only destination grants on the remaining hosts.
  throw UnimplementedError(
    'VaultCreationAccess is not configured for this host',
  );
}

/// Lends a destination to a Rust-owned create-only transaction.
abstract interface class VaultCreationAccess {
  Future<VaultCreationScope?> open({
    required String? selection,
    required String filename,
    int? host,
    required String attempt,
  });

  Future<VaultCreationScope?> renew({
    required BridgeCreationGrantSource source,
    required int host,
    required int request,
    required String attempt,
  });

  Future<VaultLocation> activate({
    required int host,
    required int request,
    required int registration,
    required String attempt,
  });

  Future<void> close(String attempt);
}

class ChannelVaultCreationAccess implements VaultCreationAccess {
  const ChannelVaultCreationAccess(this.channel, {this.bindLocation});

  final MethodChannel channel;
  final VaultLocation Function(VaultLocation)? bindLocation;

  Future<Object?> _invoke(String method, Map<String, Object?> args) async {
    try {
      return await channel.invokeMethod<Object>(method, args);
    } on MissingPluginException {
      // TODO: Register create-only destination methods when bringing up a host.
      throw UnimplementedError(
        'Vault creation platform method $method is not registered',
      );
    }
  }

  @override
  Future<VaultCreationScope?> open({
    required String? selection,
    required String filename,
    int? host,
    required String attempt,
  }) async => _decodeScope(
    await _invoke('prepareCreationScope', {
      'selection': selection,
      'filename': filename,
      if (host != null) 'host': host,
      'attempt': attempt,
      'prompt': PickerPrompts.createVault,
    }),
  );

  @override
  Future<VaultCreationScope?> renew({
    required BridgeCreationGrantSource source,
    required int host,
    required int request,
    required String attempt,
  }) async => _decodeScope(
    await _invoke('renewCreationScope', {
      'source': source.name,
      'host': host,
      'request': request,
      'attempt': attempt,
      'prompt': PickerPrompts.allowVaultFolder,
    }),
  );

  @override
  Future<VaultLocation> activate({
    required int host,
    required int request,
    required int registration,
    required String attempt,
  }) async {
    final location = VaultLocation.parse(
      await _invoke('activateCreatedVault', {
        'host': host,
        'request': request,
        'registration': registration,
        'attempt': attempt,
      }),
    );
    if (location == null)
      throw PlatformException(code: vaultCreatedNotOpenedCode);
    return bindLocation?.call(location) ?? location;
  }

  @override
  Future<void> close(String attempt) async {
    try {
      final reply = await channel.invokeMethod<Object>('endCreationScope', {
        'attempt': attempt,
      });
      if (reply is! bool) {
        throw PlatformException(
          code: 'file_access',
          message: '无法确认新建密码库的文件授权已撤销。',
        );
      }
    } on MissingPluginException {
      // TODO: Register withdrawal of create-only file grants on this host.
      throw UnimplementedError(
        'Vault creation scope release is not registered',
      );
    }
  }
}
