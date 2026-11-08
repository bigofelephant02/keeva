import 'package:flutter/services.dart';

import '../src/rust/api.dart' as frb;
import '../platform/document_files.dart';
import '../platform/contracts.dart' show PlatformFailure;
import 'editing_state.dart';
import 'session_write_state.dart';

class _AuthorizationCanceled implements Exception {
  const _AuthorizationCanceled();
}

const _platform = MethodChannel('dev.keeplune/core');
const _maxInteger = 0x7fffffffffffffff;
bool _positive(Object? value) =>
    value is int && value > 0 && value <= _maxInteger;
bool _opaque(BigInt value) =>
    value > BigInt.zero && value <= BigInt.from(_maxInteger);
PlatformException _stale() =>
    PlatformException(code: 'core_4', message: '本次授权已失效，请重新打开密码库核对；保留的修改不会被清空');
PlatformException _uncertain() => PlatformException(
  code: 'core_15',
  message: '无法确认本次授权结果，请重新打开密码库核对；保留的修改不会被清空',
);

/// Directory selection and observer ownership stay on macOS. The Rust operation
/// exclusively binds/reconciles the writer, preserving the original revision.
Future<bool> authorizeVaultEditing({
  required String? selection,
  required BridgeUnlockState? session,
  required bool Function() isCurrent,
}) async {
  if (!isCurrent() || selection == null) throw _stale();
  final before = session == null
      ? null
      : await readSessionWriteState(session, isCurrent: isCurrent);
  if (!isCurrent()) throw _stale();
  final scope = await _platform.invokeMapMethod<String, dynamic>(
    'selectVaultWriteScope',
    {
      'selection': selection,
      if (session != null) ...{
        'host': session.host,
        'handle': session.handle,
        'epoch': session.epoch,
      },
    },
  );
  if (scope == null) return false;
  if (session == null) {
    if (!isCurrent() ||
        scope['selection'] != selection ||
        scope['grantOnly'] != true)
      throw _stale();
    return true;
  }
  if (!_positive(scope['registration']))
    throw PlatformException(code: 'core_1', message: '无法确认文件授权，请重新打开密码库');
  final registration = scope['registration'] as int;
  frb.BridgeEditingAuthorization? value;
  bool validReceipt = false, completed = false;
  try {
    if (!isCurrent() ||
        scope['selection'] != selection ||
        scope['host'] != session.host ||
        scope['handle'] != session.handle ||
        scope['epoch'] != session.epoch ||
        !_positive(scope['source']) ||
        scope['ticket'] is! String ||
        (scope['ticket'] as String).isEmpty)
      throw _stale();
    final previousWriter = scope['previousWriter'],
        previousAuthority = scope['previousAuthority'];
    if ((previousWriter != null || previousAuthority != null) &&
        (!_positive(previousWriter) || !_positive(previousAuthority)))
      throw _stale();
    try {
      value = await frb.authorizeVaultEditing(
        hostHandle: BigInt.from(session.host),
        sourceHandle: BigInt.from(scope['source'] as int),
        registration: BigInt.from(registration),
        sessionHandle: BigInt.from(session.handle),
        epoch: BigInt.from(session.epoch),
        expectedRevision: before!.revision,
        previousWriter: previousWriter == null
            ? null
            : BigInt.from(previousWriter as int),
        previousAuthority: previousAuthority == null
            ? null
            : BigInt.from(previousAuthority as int),
      );
      validReceipt =
          value.host == BigInt.from(session.host) &&
          value.source == BigInt.from(scope['source'] as int) &&
          value.sessionHandle == BigInt.from(session.handle) &&
          value.epoch == BigInt.from(session.epoch) &&
          value.registration == BigInt.from(registration) &&
          _opaque(value.writer) &&
          _opaque(value.authority) &&
          value.revision == before.revision &&
          value.savedRevision >= BigInt.zero &&
          value.savedRevision <= value.revision &&
          value.sourceEpoch > BigInt.zero &&
          value.sourceEpoch <= ((BigInt.one << 64) - BigInt.one) &&
          value.reusedWriter == (previousWriter != null) &&
          (previousWriter == null ||
              value.writer == BigInt.from(previousWriter as int));
      if (!validReceipt) throw _uncertain();
      if (!isCurrent()) throw const _AuthorizationCanceled();
      final adopted = await _platform.invokeMethod<bool>(
        'adoptEditingAuthorization',
        {
          'selection': selection,
          'ticket': scope['ticket'],
          'registration': registration,
          'host': session.host,
          'source': scope['source'],
          'handle': session.handle,
          'epoch': session.epoch,
          'writer': value.writer.toInt(),
          'authority': value.authority.toInt(),
          'reusedWriter': value.reusedWriter,
        },
      );
      if (adopted != true || !isCurrent()) throw const _AuthorizationCanceled();
      await frb.confirmEditingAuthorization(
        hostHandle: BigInt.from(session.host),
        sourceHandle: value.source,
        registration: BigInt.from(registration),
        sessionHandle: BigInt.from(session.handle),
        epoch: BigInt.from(session.epoch),
        writer: value.writer,
        authority: value.authority,
      );
      if (!isCurrent()) throw const _AuthorizationCanceled();
      final accepted = await _platform.invokeMethod<bool>(
        'closeEditingAuthorizationScope',
        {'registration': registration, 'complete': true},
      );
      if (accepted != true || !isCurrent())
        throw const _AuthorizationCanceled();
      completed = true;
      return true;
    } on frb.BridgeEditingAuthorizationError catch (error) {
      throw _editingError(error);
    } on _AuthorizationCanceled {
      throw _stale();
    } catch (_) {
      throw _uncertain();
    }
  } finally {
    if (!completed) {
      if (validReceipt && value != null) {
        try {
          await frb.abandonEditingAuthorization(
            hostHandle: BigInt.from(session.host),
            sessionHandle: BigInt.from(session.handle),
            epoch: BigInt.from(session.epoch),
            writer: value.writer,
            authority: value.authority,
            reusedWriter: value.reusedWriter,
          );
        } catch (_) {
          /* Scope-owned pending result also performs exact cleanup. */
        }
      }
      try {
        await _platform.invokeMethod<bool>('closeEditingAuthorizationScope', {
          'registration': registration,
          'complete': false,
        });
      } catch (_) {
        /* Source reset may already have closed the exact selection. */
      }
    }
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
        message: '无法找到原文件，请重新定位密码库或另存保留的修改',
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
  required MethodChannel channel,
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
    adopt: (value) async =>
        await channel.invokeMethod<bool>('adoptUnlockEditing', {
          'selection': session.selection,
          'ticket': ticket,
          'host': session.host,
          'source': source,
          'registration': registration,
          'handle': session.handle,
          'epoch': session.epoch,
          'writer': value.writer.toInt(),
          'authority': value.authority.toInt(),
          'reusedWriter': false,
        }) == true,
  );
}

/// A missing file grant leaves the authenticated session available for browsing.
/// Once Rust authorization begins, an uncertain result must be reconciled.
Future<frb.BridgeEditingAuthorization?> authorizeDocumentEditing({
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
  } on PlatformFailure catch (error) {
    if (error.code != 'file_access') rethrow;
    if (!isCurrent()) throw _stale();
    return null;
  } on PlatformException catch (error) {
    if (error.code != 'file_access') rethrow;
    if (!isCurrent()) throw _stale();
    return null;
  }
  try {
    return await _authorizeFreshEditing(
      session: session,
      source: source,
      registration: registration,
      isCurrent: isCurrent,
      claim: access.claimEditing,
    );
  } finally {
    await access.closeRestoreScope(host, registration);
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
  frb.BridgeEditingAuthorization? value;
  var validReceipt = false, confirmed = false;
  try {
    if (!isCurrent() || !_positive(source) || !_positive(registration)) {
      throw _stale();
    }
    final before = await readSessionWriteState(session, isCurrent: isCurrent);
    if (!isCurrent()) throw _stale();
    try {
      value = await frb.authorizeVaultEditing(
        hostHandle: BigInt.from(session.host),
        sourceHandle: BigInt.from(source),
        registration: BigInt.from(registration),
        sessionHandle: BigInt.from(session.handle),
        epoch: BigInt.from(session.epoch),
        expectedRevision: before.revision,
        previousWriter: null,
        previousAuthority: null,
      );
    } on frb.BridgeEditingAuthorizationError {
      rethrow;
    } catch (_) {
      throw _uncertain();
    }
    validReceipt =
        value.host == BigInt.from(session.host) &&
        value.source == BigInt.from(source) &&
        value.sessionHandle == BigInt.from(session.handle) &&
        value.epoch == BigInt.from(session.epoch) &&
        value.registration == BigInt.from(registration) &&
        _opaque(value.writer) &&
        _opaque(value.authority) &&
        value.revision == before.revision &&
        value.savedRevision >= BigInt.zero &&
        value.savedRevision <= value.revision &&
        value.sourceEpoch > BigInt.zero &&
        value.sourceEpoch <= ((BigInt.one << 64) - BigInt.one) &&
        !value.reusedWriter;
    if (!validReceipt) throw _uncertain();
    if (!isCurrent()) throw _stale();
    if (adopt != null && (!await adopt(value) || !isCurrent())) throw _stale();
    try {
      await frb.confirmEditingAuthorization(
        hostHandle: BigInt.from(session.host),
        sourceHandle: BigInt.from(source),
        registration: BigInt.from(registration),
        sessionHandle: BigInt.from(session.handle),
        epoch: BigInt.from(session.epoch),
        writer: value.writer,
        authority: value.authority,
      );
    } on frb.BridgeEditingAuthorizationError {
      rethrow;
    } catch (_) {
      throw _uncertain();
    }
    if (!isCurrent()) throw _stale();
    if (claim != null && (!await claim(value) || !isCurrent())) throw _stale();
    confirmed = true;
    return value;
  } on frb.BridgeEditingAuthorizationError catch (error) {
    throw _editingError(error);
  } on PlatformException {
    rethrow;
  } catch (_) {
    throw _uncertain();
  } finally {
    if (!confirmed && validReceipt && value != null) {
      await abandonUnlockVaultEditing(
        host: BigInt.from(session.host),
        handle: BigInt.from(session.handle),
        epoch: BigInt.from(session.epoch),
        writer: value.writer,
        authority: value.authority,
      );
    }
  }
}

Future<void> abandonUnlockVaultEditing({
  required BigInt host,
  required BigInt handle,
  required BigInt epoch,
  required BigInt writer,
  required BigInt authority,
}) async {
  try {
    await frb.abandonEditingAuthorization(
      hostHandle: host,
      sessionHandle: handle,
      epoch: epoch,
      writer: writer,
      authority: authority,
      reusedWriter: false,
    );
  } catch (_) {
    // Scope withdrawal also cleans its exact unclaimed result after lost ACK.
  }
}
