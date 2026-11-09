import 'package:flutter/services.dart';

import '../src/rust/api.dart' as frb;
import 'editing_state.dart';

import '../platform/session_copy_access.dart';
import '../platform/contracts.dart' show VaultLocation;

const _maxInteger = 0x7fffffffffffffff;
PlatformException _stale() =>
    PlatformException(code: 'core_4', message: '另存操作已失效，请核对所选文件后重试');
PlatformException _pending() => PlatformException(
  code: 'save_as_pending',
  message: '另存结果尚未确认。请检查同一位置的文件；原文件不会被覆盖。',
);
PlatformException _prepareFailed() =>
    PlatformException(code: 'save_as', message: '无法准备另存，请检查所选位置或重新打开密码库后重试');

VaultLocation verifiedCopyLocation(
  VaultLocation? location, {
  required String? originalSelection,
}) {
  if (location == null || location.selection == originalSelection) {
    throw PlatformException(
      code: 'saved_not_opened',
      message: '副本已写入，但未能打开。请使用“打开密码库”重新选择副本。',
    );
  }
  return location;
}

CopyOutputScope _verifiedScope(
  CopyOutputScope scope,
  BridgeUnlockState session, {
  String? ticket,
}) {
  if (scope.host != session.host ||
      scope.handle != session.handle ||
      scope.epoch != session.epoch ||
      scope.selection != session.selection ||
      (ticket != null && scope.ticket != ticket)) {
    throw _stale();
  }
  return scope;
}

/// Holds only an opaque Rust plan and its exact UI receipt, never a copy model.
class SessionCopyRequest {
  SessionCopyRequest._(
    this.session,
    this.revision,
    this.request,
    this._scope,
    this._isCurrent,
    this._access,
  );
  final BridgeUnlockState session;
  final BigInt revision;
  final int request;
  CopyOutputScope _scope;
  final bool Function() _isCurrent;
  final SessionCopyAccess _access;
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
    CopyOutputScope? value;
    try {
      value = await _access.check(_scope.ticket, request);
    } on FormatException {
      throw _stale();
    } on UnimplementedError {
      rethrow;
    } catch (_) {
      throw _pending();
    }
    if (!_isCurrent()) throw _stale();
    if (value == null) return false;
    _scope = _verifiedScope(value, session, ticket: _scope.ticket);
    return true;
  }

  bool _copyAvailable = false;
  bool get copyAvailable => _copyAvailable;

  /// Rust has confirmed creation. Native prepares only a read bookmark and a
  /// private-directory lease; the original session is hidden before completion.
  Future<void> finish({required void Function() onClosing}) async {
    if (_closed || !_isCurrent()) throw _stale();
    try {
      final raw = await _access.completion(_scope.ticket, request);
      if (!_isCurrent()) throw _stale();
      if (raw == null) throw _pending();
      final completion = _verifiedScope(raw, session, ticket: _scope.ticket);
      _copyAvailable = true;
      final hidden = await _access.hideOriginal(_scope.ticket, request);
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
    } on FormatException {
      throw _stale();
    } on UnimplementedError {
      rethrow;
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

  Future<VaultLocation> openSavedCopy() async {
    if (_closed || !_isCurrent() || !_copyAvailable) throw _stale();
    final receipt = await _access.open(_scope.ticket, request);
    if (_closed) throw _stale();
    return verifiedCopyLocation(receipt, originalSelection: session.selection);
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
    await _end(_access, _scope.ticket);
  }
}

Future<void> _end(SessionCopyAccess access, String ticket) async {
  try {
    await access.close(ticket);
  } catch (_) {
    /* Lock/source reset may already have retired this selection. */
  }
}

Future<SessionCopyRequest?> prepareSessionCopy({
  required SessionCopyAccess access,
  required BridgeUnlockState session,
  required BigInt expectedRevision,
  required bool Function() isCurrent,
}) async {
  if (!isCurrent() ||
      session.selection.isEmpty ||
      expectedRevision < BigInt.zero ||
      expectedRevision > BigInt.from(_maxInteger))
    throw _stale();
  final CopyOutputScope? raw;
  try {
    raw = await access.choose(session);
  } on FormatException {
    throw _stale();
  } on UnimplementedError {
    rethrow;
  } catch (_) {
    throw _prepareFailed();
  }
  if (raw == null) {
    if (!isCurrent()) throw _stale();
    return null;
  }
  final ticket = raw.ticket;
  int? request;
  bool adopted = false;
  try {
    final scope = _verifiedScope(raw, session);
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
      accepted = await access.adopt(
        session,
        registration: scope.registration,
        request: request,
        ticket: scope.ticket,
      );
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
      access,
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
      await _end(access, ticket);
    }
  }
}
