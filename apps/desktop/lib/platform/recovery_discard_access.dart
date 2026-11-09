import 'package:flutter/services.dart';

typedef RecoveryDiscardScope = ({
  int host,
  int source,
  int registration,
  String selection,
  String attempt,
});

/// Borrows the exact file grant for a Rust-owned discard confirmation.
abstract interface class RecoveryDiscardAccess {
  Future<RecoveryDiscardScope?> open(String selection, String attempt);
  Future<bool> revokePresentation(RecoveryDiscardScope scope, int ticket);
  Future<void> close(String attempt);
}

class ChannelRecoveryDiscardAccess implements RecoveryDiscardAccess {
  const ChannelRecoveryDiscardAccess(this.channel);

  final MethodChannel channel;
  static const _maximum = 0x7fffffffffffffff;

  @override
  Future<RecoveryDiscardScope?> open(String selection, String attempt) async {
    final raw = await channel.invokeMapMethod<String, dynamic>(
      'prepareRecoveryDiscardScope',
      {'selection': selection, 'attempt': attempt},
    );
    if (raw == null) return null;
    final host = raw['host'], source = raw['source'];
    final registration = raw['registration'];
    final selected = raw['selection'], ticket = raw['ticket'];
    if (host is! int || host <= 0 || host > _maximum ||
        source is! int || source < 0 || source > _maximum ||
        registration is! int || registration <= 0 || registration > _maximum ||
        selected is! String || ticket is! String) {
      throw const FormatException('Invalid recovery discard scope');
    }
    return (
      host: host,
      source: source,
      registration: registration,
      selection: selected,
      attempt: ticket,
    );
  }

  @override
  Future<bool> revokePresentation(RecoveryDiscardScope scope, int ticket) async =>
      await channel.invokeMethod<bool>('revokeDiscardPresentation', {
        'host': scope.host,
        'source': scope.source,
        'selection': scope.selection,
        'attempt': scope.attempt,
        'registration': scope.registration,
        'ticket': ticket,
      }) == true;

  @override
  Future<void> close(String attempt) async {
    await channel.invokeMethod<bool>('endRecoveryDiscardScope', {
      'attempt': attempt,
    });
  }
}
