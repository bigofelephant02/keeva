import 'package:flutter/services.dart';

import '../src/rust/api.dart' as frb;
import '../platform/document_files.dart';
import '../platform/editing_authorization_access.dart';
import 'editing_state.dart';
import 'session_write_state.dart';

const _maxInteger = 0x7fffffffffffffff;
bool _positive(Object? value) =>
    value is int && value > 0 && value <= _maxInteger;
PlatformException _stale() =>
    PlatformException(code: 'core_4', message: '本次授权已失效，请重新打开密码库核对；保留的修改不会被清空');
PlatformException _uncertain() => PlatformException(
  code: 'core_15',
  message: '无法确认本次授权结果，请重新打开密码库核对；保留的修改不会被清空',
);

/// Directory selection and observer ownership stay on macOS. The Rust operation
/// exclusively binds/reconciles the writer, preserving the original revision.
Future<bool> authorizeVaultEditing({
  required EditingAuthorizationAccess access,
  required String? selection,
  required BridgeUnlockState? session,
  required bool Function() isCurrent,
}) async {
  if (!isCurrent() || selection == null) throw _stale();
  final before = session == null
      ? null
      : await readSessionWriteState(session, isCurrent: isCurrent);
  if (!isCurrent()) throw _stale();
  final scope = await access.select(selection, session);
  if (scope == null) {
    if (!isCurrent()) throw _stale();
    return false;
  }
  if (scope is EditingDirectoryGrant) {
    if (session != null || !isCurrent()) throw _stale();
    return true;
  }
  final grant = scope as EditingSessionScope;
  final registration = grant.registration;
  Object? callbackFailure;
  var completed = false;
  Future<bool> transport(Future<bool> Function() action) async {
    try {
      return await action();
    } catch (error) {
      callbackFailure ??= error;
      return false;
    }
  }

  try {
    if (session == null || !isCurrent()) throw _stale();
    await frb.runEditingHandoff(
      host: BigInt.from(session.host),
      source: BigInt.from(grant.source),
      registration: BigInt.from(registration),
      session: BigInt.from(session.handle),
      epoch: BigInt.from(session.epoch),
      expectedRevision: before!.revision,
      previousWriter: grant.previousWriter == null
          ? null
          : BigInt.from(grant.previousWriter!),
      previousAuthority: grant.previousAuthority == null
          ? null
          : BigInt.from(grant.previousAuthority!),
      adopt: (value) =>
          transport(() => access.adopt(selection, grant.ticket, value)),
      claim: (_) => transport(() => access.close(registration, complete: true)),
      isCurrent: () async => isCurrent(),
    );
    completed = true;
    return true;
  } on frb.BridgeEditingAuthorizationError catch (error) {
    if (error == frb.BridgeEditingAuthorizationError.commitUncertain)
      throw _uncertain();
    final failure = callbackFailure;
    if (failure is UnimplementedError || failure is PlatformException)
      throw failure!;
    if (failure != null) throw _uncertain();
    throw _editingError(error);
  } finally {
    if (!completed) await access.close(registration, complete: false);
  }
}

PlatformException _editingError(frb.BridgeEditingAuthorizationError error) =>
    switch (error) {
      frb.BridgeEditingAuthorizationError.invalidArgument => PlatformException(
        code: 'core_1',
        message: '文件授权信息无效，请重新打开密码库',
      ),
      frb.BridgeEditingAuthorizationError.invalidHandle ||
      frb.BridgeEditingAuthorizationError.locked ||
      frb.BridgeEditingAuthorizationError.staleEpoch => _stale(),
      frb.BridgeEditingAuthorizationError.conflict => PlatformException(
        code: 'core_10',
        message: '文件或密码库状态已改变，请重新打开核对；保留的修改不会被清空',
      ),
      frb.BridgeEditingAuthorizationError.unsupportedFormat =>
        PlatformException(code: 'core_7', message: '当前密码库不支持安全编辑，请保留原文件'),
      frb.BridgeEditingAuthorizationError.notFound => PlatformException(
        code: 'core_11',
        message: '无法找到密码库原文件。请确认文件或外置磁盘可用，再重新打开密码库。',
      ),
      frb.BridgeEditingAuthorizationError.resourceLimit => PlatformException(
        code: 'core_9',
        message: '暂时无法处理此次授权，请关闭后重新打开密码库',
      ),
      frb.BridgeEditingAuthorizationError.storageUnavailable =>
        PlatformException(code: 'core_13', message: '无法访问文件，请检查磁盘与文件夹权限后重试'),
      frb.BridgeEditingAuthorizationError.recoveryRequired => PlatformException(
        code: 'core_14',
        message: '需要核对上次保存结果，请重新打开密码库；保留的修改不会被清空',
      ),
      _ => _uncertain(),
    };

/// Authorize a freshly unlocked token using only its existing platform grant.
/// The caller owns the ordinary unlock scope and must close it even when an
/// authorization reply is lost. No directory selector is invoked here.
Future<frb.BridgeEditingAuthorization> authorizeUnlockVaultEditing({
  required Future<bool> Function(frb.BridgeEditingAuthorization) adopt,
  required BridgeUnlockState session,
  required int source,
  required int registration,
  required String ticket,
  required bool Function() isCurrent,
}) {
  if (ticket.isEmpty || ticket.length > 256) return Future.error(_stale());
  return _authorizeFreshEditing(
    session: session,
    source: source,
    registration: registration,
    isCurrent: isCurrent,
    adopt: adopt,
  );
}

/// Claims the writer for an authenticated document session configured for edits.
/// An uncertain result must be reconciled before publishing the session.
Future<frb.BridgeEditingAuthorization> authorizeDocumentEditing({
  required DocumentEditingAccess access,
  required BridgeUnlockState session,
  required int source,
  required bool Function() isCurrent,
}) async {
  if (!session.editable || !isCurrent() || !_positive(source)) throw _stale();
  final host = BigInt.from(session.host);
  final int registration;
  try {
    registration = await access.openRestoreScope(
      session.selection,
      host,
      BigInt.from(source),
    );
  } on MissingPluginException {
    // TODO: Register the document writer scope when bringing up a new host.
    throw UnimplementedError(
      'Document writer scope is not registered for this host',
    );
  }
  var closing = false;
  Future<bool> close() async {
    closing = true;
    await access.closeRestoreScope(host, registration);
    return true;
  }

  try {
    return await _authorizeFreshEditing(
      session: session,
      source: source,
      registration: registration,
      isCurrent: isCurrent,
      claim: (_) => close(),
    );
  } finally {
    if (!closing) await close();
  }
}

Future<frb.BridgeEditingAuthorization> _authorizeFreshEditing({
  required BridgeUnlockState session,
  required int source,
  required int registration,
  required bool Function() isCurrent,
  Future<bool> Function(frb.BridgeEditingAuthorization)? adopt,
  Future<bool> Function(frb.BridgeEditingAuthorization)? claim,
}) async {
  Object? callbackFailure;
  Future<bool> transport(Future<bool> Function() action) async {
    try {
      return await action();
    } catch (error) {
      callbackFailure ??= error;
      return false;
    }
  }

  try {
    return await frb.runEditingHandoff(
      host: BigInt.from(session.host),
      source: BigInt.from(source),
      registration: BigInt.from(registration),
      session: BigInt.from(session.handle),
      epoch: BigInt.from(session.epoch),
      adopt: (value) => transport(() async => await adopt?.call(value) ?? true),
      claim: (value) => transport(() async => await claim?.call(value) ?? true),
      isCurrent: () async => isCurrent(),
    );
  } on frb.BridgeEditingAuthorizationError catch (error) {
    if (error == frb.BridgeEditingAuthorizationError.commitUncertain)
      throw _uncertain();
    final failure = callbackFailure;
    if (failure is UnimplementedError || failure is PlatformException)
      throw failure!;
    if (failure != null) throw _uncertain();
    throw _editingError(error);
  }
}

Future<void> abandonUnlockVaultEditing({
  required BigInt host,
  required BigInt handle,
  required BigInt epoch,
  required BigInt writer,
  required BigInt authority,
}) => _abandonAuthorization(
  host: host,
  handle: handle,
  epoch: epoch,
  writer: writer,
  authority: authority,
  reusedWriter: false,
);

Future<void> _abandonAuthorization({
  required BigInt host,
  required BigInt handle,
  required BigInt epoch,
  required BigInt writer,
  required BigInt authority,
  required bool reusedWriter,
}) async {
  try {
    await frb.abandonEditingAuthorization(
      hostHandle: host,
      sessionHandle: handle,
      epoch: epoch,
      writer: writer,
      authority: authority,
      reusedWriter: reusedWriter,
    );
  } on UnimplementedError {
    rethrow;
  } catch (_) {
    // Scope withdrawal also cleans its exact unclaimed result after lost ACK.
  }
}
