import 'package:flutter/services.dart';

import '../platform/contracts.dart' show VaultLocation;
import '../platform/vault_creation_access.dart';
import '../src/rust/api.dart' as frb;

export '../platform/vault_creation_access.dart' show vaultCreatedNotOpenedCode;

typedef VaultCreationOutcome = frb.BridgeCreationOutcome;

extension VaultCreationOutcomePresentation on VaultCreationOutcome {
  bool get keepsDestination => frb.creationKeepsDestination(outcome: this);
}

VaultCreationOutcome nextVaultCreationOutcome(
  VaultCreationAttempt? attempt, {
  PlatformException? failure,
}) => frb.creationFlowOutcome(flow: attempt?._flow, failure: failure?.code);

const vaultCreationUnconfirmedMessage = '无法确认密码库是否已创建，请先检查保存位置。';
PlatformException vaultCreatedNotOpened() => PlatformException(
  code: vaultCreatedNotOpenedCode,
  message: '密码库已创建，但未能打开。请使用“打开密码库”选择它。',
);
PlatformException _stale() =>
    PlatformException(code: 'core_4', message: '创建操作已失效，请重新选择保存位置');
PlatformException _uncertain() => PlatformException(
  code: 'core_15',
  message: vaultCreationUnconfirmedMessage,
);
PlatformException _failure(frb.BridgeVaultCreationError error) =>
    switch (error) {
      frb.BridgeVaultCreationError.invalidHandle ||
      frb.BridgeVaultCreationError.staleEpoch => _stale(),
      frb.BridgeVaultCreationError.conflict => PlatformException(
        code: 'core_10',
        message: '所选位置已有其他文件，请选择另一个保存位置。',
      ),
      frb.BridgeVaultCreationError.resourceLimit => PlatformException(
        code: 'core_9',
        message: '当前资源不足，无法创建密码库，请稍后重试',
      ),
      frb.BridgeVaultCreationError.storageUnavailable => PlatformException(
        code: 'core_13',
        message: '无法访问保存位置，请检查磁盘和文件权限后重试',
      ),
      frb.BridgeVaultCreationError.recoveryRequired ||
      frb.BridgeVaultCreationError.commitUncertain => _uncertain(),
      frb.BridgeVaultCreationError.invalidArgument => PlatformException(
        code: 'core_1',
        message: '无法创建密码库，请检查名称和主密码后重试',
      ),
      frb.BridgeVaultCreationError.notFound => PlatformException(
        code: 'core_11',
        message: '创建操作已结束，请重新选择保存位置',
      ),
      _ => _uncertain(),
    };

/// Holds a Rust workflow reference and translates platform capabilities. No
/// candidate, retry, reconciliation or retirement state is duplicated in Dart.
class VaultCreationAttempt {
  VaultCreationAttempt({
    required this.access,
    required this.selection,
    required this.isCurrent,
    this.destinationHost,
  });
  final VaultCreationAccess access;
  final String? selection;
  final int? destinationHost;
  final bool Function() isCurrent;
  BigInt? _flow;
  bool _closed = false;
  Future<void>? _closing;

  Future<
    ({VaultLocation? location, VaultCreationOutcome outcome, String? message})
  >
  submit({
    required String title,
    required String password,
    required bool Function() canOpen,
  }) async {
    Object? unavailable;
    PlatformException? platformFailure;
    // Keep the platform capability object alive across the Rust DTO roundtrip.
    // PreparedVaultLocation carries the atomic adoption operation; flattening
    // it into VaultLocation would silently skip that capability on publication.
    VaultLocation? activatedLocation;
    Future<frb.BridgeCreationScopeReply> scope(
      Future<VaultCreationScope?> Function() action,
    ) async {
      try {
        final value = await action();
        return frb.BridgeCreationScopeReply(
          scope: value == null
              ? null
              : frb.BridgeCreationScope(
                  host: BigInt.from(value.host),
                  registration: BigInt.from(value.registration),
                  selection: value.selection,
                  ticket: value.ticket,
                ),
        );
      } on UnimplementedError catch (error) {
        unavailable = error;
        return const frb.BridgeCreationScopeReply(error: 'unavailable');
      } on PlatformException catch (error) {
        platformFailure = error;
        return frb.BridgeCreationScopeReply(error: error.code);
      } catch (_) {
        return const frb.BridgeCreationScopeReply(error: 'core_15');
      }
    }

    try {
      if (_closed || !isCurrent()) throw _stale();
      final flow = _flow ??= frb.startCreationFlow(
        host: destinationHost == null ? null : BigInt.from(destinationHost!),
        selection: selection,
      );
      final result = await frb.submitCreationFlow(
        flow: flow,
        title: title,
        password: password,
        open: (ticket, filename) => scope(
          () => access.open(
            selection: selection,
            filename: filename,
            host: destinationHost,
            attempt: ticket,
          ),
        ),
        renew: (host, request, ticket) => scope(
          () => access.renew(
            host: host.toInt(),
            request: request.toInt(),
            attempt: ticket,
          ),
        ),
        activate: (receipt, ticket) async {
          try {
            final value = await access.activate(
              host: receipt.host.toInt(),
              request: receipt.request.toInt(),
              registration: receipt.registration.toInt(),
              attempt: ticket,
            );
            activatedLocation = value;
            return frb.BridgeCreatedLocationReply(
              location: frb.BridgeCreatedLocation(
                selection: value.selection,
                name: value.name,
              ),
            );
          } on UnimplementedError catch (error) {
            unavailable = error;
            return const frb.BridgeCreatedLocationReply(error: 'unavailable');
          } on PlatformException catch (error) {
            platformFailure = error;
            return frb.BridgeCreatedLocationReply(error: error.code);
          } catch (_) {
            return const frb.BridgeCreatedLocationReply(
              error: 'created_not_opened',
            );
          }
        },
        close: _release,
        isCurrent: () => !_closed && isCurrent() && canOpen(),
      );
      if (unavailable != null) throw unavailable!;
      final location = result.location;
      if (location != null && activatedLocation?.selection != location.selection) {
        throw _uncertain();
      }
      return (
        location: location == null
            ? null
            : activatedLocation,
        outcome: result.outcome,
        message: result.error == null || result.error == 'cancelled'
            ? null
            : platformFailure?.code == result.error
            ? platformFailure?.message
            : _message(result.error!),
      );
    } on frb.BridgeVaultCreationError catch (error) {
      final failure = _failure(error);
      return (
        location: null,
        outcome: nextVaultCreationOutcome(this, failure: failure),
        message: failure.message,
      );
    }
  }

  Future<bool> _release(String ticket) async {
    try {
      await access.close(ticket);
      return true;
    } catch (_) {
      return false;
    }
  }

  Future<void> close() {
    _closed = true;
    return _closing ??= _close();
  }

  Future<void> _close() async {
    final flow = _flow;
    _flow = null;
    if (flow == null) return;
    try {
      await frb.closeCreationFlow(flow: flow, close: _release);
    } on frb.BridgeVaultCreationError {
      throw PlatformException(
        code: creationRetirementUnconfirmedCode,
        message: '无法确认创建操作已取消，请先检查保存位置。',
      );
    }
  }
}

String _message(String code) => switch (code) {
  'core_1' => '无法创建密码库，请检查名称和主密码后重试',
  'core_4' => '创建操作已失效，请重新选择保存位置',
  'core_9' => '当前资源不足，无法创建密码库，请稍后重试',
  'core_10' => '所选位置已有其他文件，请选择另一个保存位置。',
  'core_13' || 'file_access' => '无法访问保存位置，请检查磁盘和文件权限后重试',
  'created_not_opened' => '密码库已创建，但未能打开。请使用“打开密码库”选择它。',
  'creation_not_written' => '文件尚未创建，可以重试。现有文件不会被覆盖。',
  'creation_retirement_unconfirmed' => '无法确认创建操作已取消，请先检查保存位置。',
  _ => vaultCreationUnconfirmedMessage,
};
