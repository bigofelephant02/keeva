import 'package:flutter/services.dart';

import '../platform/recovery_discard_access.dart';
import '../src/rust/api.dart' as frb;

const _maximum = 0x7fffffffffffffff;
int _attempt = 0;
bool _positive(Object? value) => value is int && value > 0 && value <= _maximum;
bool _unsigned(Object? value) =>
    value is int && value >= 0 && value <= _maximum;
PlatformException _stale() =>
    PlatformException(code: 'core_4', message: '密码库状态已改变，请重新确认要放弃的修改');
PlatformException _uncertain() =>
    PlatformException(code: 'core_15', message: '无法确认是否已放弃修改，请重新打开密码库后重试');
PlatformException _failure(frb.BridgeRecoveryDiscardError error) =>
    switch (error) {
      frb.BridgeRecoveryDiscardError.invalidHandle ||
      frb.BridgeRecoveryDiscardError.staleEpoch => _stale(),
      frb.BridgeRecoveryDiscardError.conflict => PlatformException(
        code: 'core_10',
        message: '保留的修改已改变，较新的内容仍会保留。请重新确认。',
      ),
      frb.BridgeRecoveryDiscardError.notFound => PlatformException(
        code: 'core_11',
        message: '未找到保留的修改，请重新打开密码库',
      ),
      frb.BridgeRecoveryDiscardError.resourceLimit => PlatformException(
        code: 'core_9',
        message: '保留的修改超出当前处理范围，请稍后重试',
      ),
      frb.BridgeRecoveryDiscardError.storageUnavailable => PlatformException(
        code: 'core_13',
        message: '无法访问保留的修改，请检查磁盘和文件权限后重试',
      ),
      frb.BridgeRecoveryDiscardError.recoveryRequired => PlatformException(
        code: 'core_14',
        message: '发现未完成的文件操作，请重新打开密码库后恢复',
      ),
      frb.BridgeRecoveryDiscardError.invalidArgument => PlatformException(
        code: 'core_1',
        message: '无法确认要放弃的修改，请重新打开密码库',
      ),
      _ => _uncertain(),
    };

/// Opaque Rust confirmation and a temporary platform lease. The application
/// fixes the exact recovery witness before showing the destructive choice.
/// Merely closing this owner never locks a vault or discards its contents.
class RecoveryDiscardRequest {
  RecoveryDiscardRequest._(
    this.host,
    this.source,
    this.registration,
    this.ticket,
    this.selection,
    this._attempt,
    this._isCurrent,
    this._access,
  );
  final int host, source, registration, ticket;
  final String selection, _attempt;
  final bool Function() _isCurrent;
  final RecoveryDiscardAccess _access;
  bool _closed = false, _executed = false;

  Future<bool> _withdrawRevokedPresentation() async {
    try {
      return await _access.revokePresentation({
        'host': host,
        'source': source,
        'selection': selection,
        'attempt': _attempt,
        'registration': registration,
        'ticket': ticket,
      });
    } catch (_) {
      return false;
    }
  }

  Future<void> execute() async {
    if (_closed || _executed || !_isCurrent()) throw _stale();
    _executed = true;
    frb.BridgeRecoveryDiscardExecution result;
    try {
      result = await frb.executeRecoveryDiscard(
        hostHandle: BigInt.from(host),
        ticket: BigInt.from(ticket),
        registration: BigInt.from(registration),
      );
    } catch (_) {
      // A lost result does not prove that Rust left its old session alive.
      // Native only hides it if Rust independently confirms this exact revoke.
      await _withdrawRevokedPresentation();
      throw _uncertain();
    }
    if (result.host != BigInt.from(host) ||
        result.ticket != BigInt.from(ticket) ||
        result.registration != BigInt.from(registration)) {
      await _withdrawRevokedPresentation();
      throw _uncertain();
    }
    // Even failed retirement can have revoked the old Rust session. Withdraw
    // that exact platform presentation before surfacing its authoritative error.
    if (result.revoked) {
      final accepted = await _withdrawRevokedPresentation();
      if (accepted != true) throw _stale();
    }
    if (!_isCurrent()) throw _stale();
    if (result.error case final error?) throw _failure(error);
    if (!result.revoked) throw _uncertain();
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    try {
      await frb.cancelRecoveryDiscard(
        hostHandle: BigInt.from(host),
        ticket: BigInt.from(ticket),
      );
    } catch (_) {}
    await _end(_access, _attempt);
  }
}

Future<void> _end(RecoveryDiscardAccess access, String attempt) async {
  try {
    await access.close(attempt);
  } catch (_) {
    // Native reset may already have withdrawn this exact attempt.
  }
}

Future<RecoveryDiscardRequest> prepareRecoveryDiscard({
  required RecoveryDiscardAccess? access,
  required String? selection,
  required bool Function() isCurrent,
}) async {
  if (!isCurrent() ||
      selection == null ||
      selection.isEmpty ||
      selection.length > 128 ||
      _attempt == _maximum) {
    throw _stale();
  }
  if (access == null) {
    // TODO: Supply recovery discard authorization when bringing up each host.
    throw UnimplementedError('RecoveryDiscardAccess is not configured for this host');
  }
  final attempt = 'recovery-discard-${++_attempt}';
  int? host, ticket;
  var transferred = false;
  try {
    final raw = await access.open(selection, attempt);
    if (!isCurrent()) throw _stale();
    if (raw == null ||
        !_positive(raw['host']) ||
        !_unsigned(raw['source']) ||
        !_positive(raw['registration']) ||
        raw['selection'] != selection ||
        raw['ticket'] != attempt) {
      throw _uncertain();
    }
    host = raw['host'] as int;
    final source = raw['source'] as int;
    final registration = raw['registration'] as int;
    frb.BridgeRecoveryDiscardTicket value;
    try {
      value = await frb.prepareRecoveryDiscard(
        hostHandle: BigInt.from(host),
        source: BigInt.from(source),
        registration: BigInt.from(registration),
      );
    } on frb.BridgeRecoveryDiscardError catch (error) {
      throw _failure(error);
    } catch (_) {
      throw _uncertain();
    }
    if (value.host != BigInt.from(host) ||
        value.source != BigInt.from(source) ||
        value.registration != BigInt.from(registration) ||
        value.ticket <= BigInt.zero ||
        value.ticket > BigInt.from(_maximum)) {
      throw _stale();
    }
    ticket = value.ticket.toInt();
    if (!isCurrent()) throw _stale();
    transferred = true;
    return RecoveryDiscardRequest._(
      host,
      source,
      registration,
      ticket,
      selection,
      attempt,
      isCurrent,
      access,
    );
  } on PlatformException {
    rethrow;
  } catch (_) {
    throw _uncertain();
  } finally {
    if (!transferred) {
      if (host != null && ticket != null) {
        try {
          await frb.cancelRecoveryDiscard(
            hostHandle: BigInt.from(host),
            ticket: BigInt.from(ticket),
          );
        } catch (_) {}
      }
      await _end(access, attempt);
    }
  }
}
