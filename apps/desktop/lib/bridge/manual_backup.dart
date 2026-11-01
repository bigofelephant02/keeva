import 'package:flutter/services.dart';

import '../src/rust/api.dart' as frb;
import 'editing_state.dart';

const _platform = MethodChannel('dev.keeplune/core');
const _maxInteger = 0x7fffffffffffffff;
bool _positive(Object? value) =>
    value is int && value > 0 && value <= _maxInteger;
PlatformException _stale() =>
    PlatformException(code: 'core_4', message: '备份操作已失效，请核对所选文件后重新创建备份');
PlatformException _pending() => PlatformException(
  code: 'manual_backup_pending',
  message: '备份结果尚未确认。请检查同一位置的文件；原密码库保持不变。',
);
PlatformException _prepareFailed() =>
    PlatformException(code: 'backup', message: '无法准备备份，请检查所选位置或重新打开密码库后重试');

class _Scope {
  const _Scope(this.registration, this.ticket);
  final int registration;
  final String ticket;
}

_Scope _parseScope(
  Map<String, dynamic> raw,
  BridgeUnlockState session,
  String? ticket,
) {
  final registration = raw['registration'], key = raw['ticket'];
  if (!_positive(registration) ||
      key is! String ||
      key.isEmpty ||
      key.length > 128 ||
      raw['host'] != session.host ||
      raw['handle'] != session.handle ||
      raw['epoch'] != session.epoch ||
      raw['selection'] != session.selection ||
      (ticket != null && key != ticket))
    throw _stale();
  return _Scope(registration as int, key);
}

/// Holds only an opaque Rust plan and its exact UI receipt, never a copy model.
class ManualBackupRequest {
  ManualBackupRequest._(
    this.session,
    this.revision,
    this.request,
    this._scope,
    this._isCurrent,
  );
  final BridgeUnlockState session;
  final BigInt revision;
  final int request;
  _Scope _scope;
  final bool Function() _isCurrent;
  bool _closed = false;

  Future<frb.BridgeManualBackupOutcome> run({required bool reconcile}) async {
    if (_closed || !_isCurrent()) throw _stale();
    frb.BridgeManualBackupResult result;
    try {
      result = await frb.runManualBackup(
        hostHandle: BigInt.from(session.host),
        sessionHandle: BigInt.from(session.handle),
        epoch: BigInt.from(session.epoch),
        request: BigInt.from(request),
        registration: BigInt.from(_scope.registration),
        expectedRevision: revision,
        reconcile: reconcile,
      );
    } on frb.BridgeManualBackupError catch (error) {
      if (error == frb.BridgeManualBackupError.invalidHandle ||
          error == frb.BridgeManualBackupError.locked ||
          error == frb.BridgeManualBackupError.staleEpoch)
        throw _stale();
      throw _pending();
    } catch (_) {
      throw _pending();
    }
    if (!_isCurrent()) throw _stale();
    if (result.host != BigInt.from(session.host) ||
        result.sessionHandle != BigInt.from(session.handle) ||
        result.epoch != BigInt.from(session.epoch) ||
        result.registration != BigInt.from(_scope.registration) ||
        result.request != BigInt.from(request) ||
        result.revision != revision ||
        (!reconcile && result.outcome != frb.BridgeManualBackupOutcome.created))
      throw _pending();
    return result.outcome;
  }

  /// The user explicitly reselects the same folder. Rust checks its identity
  /// and the original basename before reconciling the retained candidate.
  Future<bool> selectCheckScope() async {
    if (_closed || !_isCurrent()) throw _stale();
    Map<String, dynamic>? value;
    try {
      value = await _platform.invokeMapMethod<String, dynamic>(
        'prepareManualBackupCheckScope',
        {'ticket': _scope.ticket, 'request': request},
      );
    } catch (_) {
      throw _pending();
    }
    if (!_isCurrent()) throw _stale();
    if (value == null) return false;
    _scope = _parseScope(value, session, _scope.ticket);
    return true;
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    try {
      await frb.cancelManualBackup(
        hostHandle: BigInt.from(session.host),
        request: BigInt.from(request),
      );
    } catch (_) {
      /* Native's exact opaque owner also closes on reset/end. */
    }
    await _end(_scope.ticket);
  }
}

Future<void> _end(String ticket) async {
  try {
    await _platform.invokeMethod<bool>('endManualBackupSelection', {
      'ticket': ticket,
    });
  } catch (_) {
    /* Lock/source reset may already have retired this selection. */
  }
}

Future<ManualBackupRequest?> prepareManualBackup({
  required BridgeUnlockState session,
  required BigInt expectedRevision,
  required bool Function() isCurrent,
}) async {
  if (!isCurrent() ||
      session.selection.isEmpty ||
      expectedRevision < BigInt.zero ||
      expectedRevision > BigInt.from(_maxInteger))
    throw _stale();
  Map<String, dynamic>? raw;
  try {
    raw = await _platform.invokeMapMethod<String, dynamic>(
      'prepareManualBackupScope',
      {
        'host': session.host,
        'handle': session.handle,
        'epoch': session.epoch,
        'selection': session.selection,
      },
    );
  } catch (_) {
    throw _prepareFailed();
  }
  if (raw == null) {
    if (!isCurrent()) throw _stale();
    return null;
  }
  final rawTicket = raw['ticket'];
  String? ticket =
      rawTicket is String && rawTicket.isNotEmpty && rawTicket.length <= 128
      ? rawTicket
      : null;
  int? request;
  bool adopted = false;
  try {
    final scope = _parseScope(raw, session, null);
    ticket = scope.ticket;
    if (!isCurrent()) throw _stale();
    frb.BridgeManualBackupReceipt result;
    try {
      result = await frb.prepareManualBackup(
        hostHandle: BigInt.from(session.host),
        sessionHandle: BigInt.from(session.handle),
        epoch: BigInt.from(session.epoch),
        registration: BigInt.from(scope.registration),
        expectedRevision: expectedRevision,
      );
    } on frb.BridgeManualBackupError catch (error) {
      throw switch (error) {
        frb.BridgeManualBackupError.conflict => PlatformException(
          code: 'core_10',
          message: '备份期间密码库状态已改变，请重新确认后创建备份',
        ),
        frb.BridgeManualBackupError.unsupportedFormat => PlatformException(
          code: 'core_7',
          message: '当前密码库暂不支持创建此备份，请使用兼容客户端备份',
        ),
        frb.BridgeManualBackupError.invalidHandle ||
        frb.BridgeManualBackupError.locked ||
        frb.BridgeManualBackupError.staleEpoch => _stale(),
        _ => _prepareFailed(),
      };
    } catch (_) {
      throw _prepareFailed();
    }
    if (result.host != BigInt.from(session.host) ||
        result.sessionHandle != BigInt.from(session.handle) ||
        result.epoch != BigInt.from(session.epoch) ||
        result.registration != BigInt.from(scope.registration) ||
        result.revision != expectedRevision ||
        result.request <= BigInt.zero ||
        result.request > BigInt.from(_maxInteger))
      throw _prepareFailed();
    request = result.request.toInt();
    if (!isCurrent()) throw _stale();
    bool? accepted;
    try {
      accepted = await _platform.invokeMethod<bool>(
        'adoptManualBackupRequest',
        {
          'host': session.host,
          'handle': session.handle,
          'epoch': session.epoch,
          'registration': scope.registration,
          'request': request,
          'ticket': scope.ticket,
        },
      );
    } catch (_) {
      throw _prepareFailed();
    }
    if (accepted != true || !isCurrent()) throw _stale();
    try {
      await frb.confirmManualBackup(
        hostHandle: BigInt.from(session.host),
        sessionHandle: BigInt.from(session.handle),
        epoch: BigInt.from(session.epoch),
        registration: BigInt.from(scope.registration),
        request: BigInt.from(request),
        expectedRevision: expectedRevision,
      );
    } catch (_) {
      throw _prepareFailed();
    }
    if (!isCurrent()) throw _stale();
    adopted = true;
    return ManualBackupRequest._(
      session,
      expectedRevision,
      request,
      scope,
      isCurrent,
    );
  } finally {
    if (!adopted) {
      if (request != null) {
        try {
          await frb.cancelManualBackup(
            hostHandle: BigInt.from(session.host),
            request: BigInt.from(request),
          );
        } catch (_) {}
      }
      if (ticket != null) await _end(ticket);
    }
  }
}
