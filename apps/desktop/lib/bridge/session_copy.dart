import 'package:flutter/services.dart';

import '../src/rust/api.dart' as frb;
import 'editing_state.dart';

const _platform = MethodChannel('dev.keeplune/core');
const _maxInteger = 0x7fffffffffffffff;
bool _positive(Object? value) =>
    value is int && value > 0 && value <= _maxInteger;
PlatformException _stale() =>
    PlatformException(code: 'core_4', message: '另存操作已失效，请核对所选文件后重试');
PlatformException _pending() => PlatformException(
  code: 'save_as_pending',
  message: '另存结果尚未确认。请检查同一位置的文件；原文件不会被覆盖。',
);
PlatformException _prepareFailed() =>
    PlatformException(code: 'save_as', message: '无法准备另存，请检查所选位置或重新打开密码库后重试');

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
class SessionCopyRequest {
  SessionCopyRequest._(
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

  Future<frb.BridgeSessionCopyOutcome> run({required bool reconcile}) async {
    if (_closed || !_isCurrent()) throw _stale();
    frb.BridgeSessionCopyResult result;
    try {
      result = await frb.runSessionCopy(
        hostHandle: BigInt.from(session.host),
        sessionHandle: BigInt.from(session.handle),
        epoch: BigInt.from(session.epoch),
        request: BigInt.from(request),
        registration: BigInt.from(_scope.registration),
        expectedRevision: revision,
        reconcile: reconcile,
      );
    } on frb.BridgeSessionCopyError catch (error) {
      if (error == frb.BridgeSessionCopyError.invalidHandle ||
          error == frb.BridgeSessionCopyError.locked ||
          error == frb.BridgeSessionCopyError.staleEpoch)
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
        (!reconcile && result.outcome != frb.BridgeSessionCopyOutcome.created))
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
        'prepareSessionCopyCheckScope',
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

  bool _copyAvailable = false;
  bool get copyAvailable => _copyAvailable;

  /// Rust has confirmed creation. Native prepares only a read bookmark and a
  /// private-directory lease; the original session is hidden before completion.
  Future<void> finish({required void Function() onClosing}) async {
    if (_closed || !_isCurrent()) throw _stale();
    try {
      final raw = await _platform.invokeMapMethod<String, dynamic>(
        'prepareSessionCopyCompletion',
        {'ticket': _scope.ticket, 'request': request},
      );
      if (!_isCurrent()) throw _stale();
      if (raw == null) throw _pending();
      final completion = _parseScope(raw, session, _scope.ticket);
      _copyAvailable = true;
      final hidden = await _platform.invokeMethod<bool>(
        'hideSessionCopyPresentation',
        {'ticket': _scope.ticket, 'request': request},
      );
      if (hidden != true || !_isCurrent()) throw _stale();
      onClosing();
      final value = await frb.finishSessionCopy(
        hostHandle: BigInt.from(session.host),
        sessionHandle: BigInt.from(session.handle),
        epoch: BigInt.from(session.epoch),
        request: BigInt.from(request),
        registration: BigInt.from(completion.registration),
        expectedRevision: revision,
      );
      if (!_isCurrent()) throw _stale();
      if (value.host != BigInt.from(session.host) ||
          value.sessionHandle != BigInt.from(session.handle) ||
          value.epoch != BigInt.from(session.epoch) ||
          value.request != BigInt.from(request) ||
          value.registration != BigInt.from(completion.registration) ||
          value.revision != revision)
        throw _pending();
    } on frb.BridgeSessionCopyError catch (error) {
      if (error == frb.BridgeSessionCopyError.invalidHandle ||
          error == frb.BridgeSessionCopyError.locked ||
          error == frb.BridgeSessionCopyError.staleEpoch)
        throw _stale();
      throw _pending();
    } on PlatformException catch (error) {
      if ({
        'stale',
        'closed',
        'locked',
        'core_2',
        'core_3',
        'core_4',
      }.contains(error.code))
        throw _stale();
      rethrow;
    } catch (_) {
      throw _pending();
    }
  }

  Future<Map<String, dynamic>> openSavedCopy() async {
    if (_closed || !_isCurrent() || !_copyAvailable) throw _stale();
    final value = await _platform.invokeMapMethod<String, dynamic>(
      'openSessionCopy',
      {'ticket': _scope.ticket, 'request': request},
    );
    if (value == null ||
        value['selection'] is! String ||
        (value['selection'] as String).isEmpty ||
        value['selection'] == session.selection ||
        value['name'] is! String ||
        (value['name'] as String).isEmpty)
      throw PlatformException(
        code: 'saved_not_opened',
        message: '副本已写入，但未能打开。请使用“打开密码库”重新选择副本。',
      );
    return value;
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    try {
      await frb.cancelSessionCopy(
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
    await _platform.invokeMethod<bool>('endSessionCopySelection', {
      'ticket': ticket,
    });
  } catch (_) {
    /* Lock/source reset may already have retired this selection. */
  }
}

Future<SessionCopyRequest?> prepareSessionCopy({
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
      'prepareSessionCopyScope',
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
    frb.BridgeSessionCopyReceipt result;
    try {
      result = await frb.prepareSessionCopy(
        hostHandle: BigInt.from(session.host),
        sessionHandle: BigInt.from(session.handle),
        epoch: BigInt.from(session.epoch),
        registration: BigInt.from(scope.registration),
        expectedRevision: expectedRevision,
      );
    } on frb.BridgeSessionCopyError catch (error) {
      throw switch (error) {
        frb.BridgeSessionCopyError.conflict => PlatformException(
          code: 'core_10',
          message: '另存期间密码库状态已改变，请重新确认后重试',
        ),
        frb.BridgeSessionCopyError.unsupportedFormat => PlatformException(
          code: 'core_7',
          message: '当前密码库暂不支持另存，请使用兼容客户端保存副本',
        ),
        frb.BridgeSessionCopyError.invalidHandle ||
        frb.BridgeSessionCopyError.locked ||
        frb.BridgeSessionCopyError.staleEpoch => _stale(),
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
      accepted = await _platform.invokeMethod<bool>('adoptSessionCopyRequest', {
        'host': session.host,
        'handle': session.handle,
        'epoch': session.epoch,
        'registration': scope.registration,
        'request': request,
        'ticket': scope.ticket,
      });
    } catch (_) {
      throw _prepareFailed();
    }
    if (accepted != true || !isCurrent()) throw _stale();
    try {
      await frb.confirmSessionCopy(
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
    return SessionCopyRequest._(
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
          await frb.cancelSessionCopy(
            hostHandle: BigInt.from(session.host),
            request: BigInt.from(request),
          );
        } catch (_) {}
      }
      if (ticket != null) await _end(ticket);
    }
  }
}
