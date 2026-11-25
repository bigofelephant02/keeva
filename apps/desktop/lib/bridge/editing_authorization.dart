import 'package:flutter/services.dart';

import '../src/rust/api.dart' as frb;
import '../platform/document_files.dart';
import '../platform/editing_authorization_access.dart';
import 'editing_state.dart';

PlatformException _stale() =>
    PlatformException(code: 'core_4', message: '本次授权已失效，请重新打开密码库核对；保留的修改不会被清空');
PlatformException _uncertain() => PlatformException(
      code: 'core_15',
      message: '无法确认本次授权结果，请重新打开密码库核对；保留的修改不会被清空',
    );

frb.BridgeEditingSessionIdentity _identity(BridgeUnlockState session) =>
    frb.BridgeEditingSessionIdentity(
      host: BigInt.from(session.host),
      session: BigInt.from(session.handle),
      epoch: BigInt.from(session.epoch),
    );

frb.BridgeSelectedEditingScope? editingScopeReceipt(EditingAuthorizationSelection? scope) =>
    switch (scope) {
            null => null,
            EditingDirectoryGrant() => const frb.BridgeSelectedEditingScope(),
            EditingSessionScope() => frb.BridgeSelectedEditingScope(
                session: frb.BridgeEditingScope(
                  source: BigInt.from(scope.source),
                  registration: BigInt.from(scope.registration),
                  replyHost: BigInt.from(scope.replyHost),
                  replyHandle: BigInt.from(scope.replyHandle),
                  replyEpoch: BigInt.from(scope.replyEpoch),
                  ticket: scope.ticket,
                  previousWriter: scope.previousWriter == null
                      ? null
                      : BigInt.from(scope.previousWriter!),
                  previousAuthority: scope.previousAuthority == null
                      ? null
                      : BigInt.from(scope.previousAuthority!),
                ),
              ),
    };

class WorkspaceGrantPort {
  WorkspaceGrantPort(this.grant, this.session);
  final EditingAuthorizationAccess? grant;
  final BridgeUnlockState session;
  Object? unavailable;
  Future<String?> _effect(Future<bool> Function() action) async {
    try {
      return await action() ? null : 'unconfirmed';
    } on UnimplementedError catch (error) {
      unavailable = error;
      return 'unavailable';
    } on PlatformException catch (error) {
      return error.code;
    } catch (_) {
      return 'unknown';
    }
  }
  Future<frb.BridgeSaveGrantReply> select(String selection) async {
    frb.BridgeSelectedEditingScope? scope;
    final failure = await _effect(() async {
      scope = editingScopeReceipt(await grant!.select(selection, session));
      return true;
    });
    return frb.BridgeSaveGrantReply(scope: scope, failure: failure);
  }
  Future<String?> adopt(String ticket, frb.BridgeEditingAuthorization receipt) =>
      _effect(() => grant!.adopt(session.selection, ticket, receipt));
  Future<String?> close(BigInt registration, bool complete) => _effect(() async {
    final claimed = await grant!.close(registration.toInt(), complete: complete);
    return !complete || claimed;
  });
}

/// The platform lends directory capabilities. Rust checks the revision and
/// chooses whether to claim or withdraw the exact registration.
Future<bool> authorizeVaultEditing({
  required EditingAuthorizationAccess access,
  required String? selection,
  int? expectedRevision,
  required BridgeUnlockState? session,
  required bool Function() isCurrent,
}) =>
    _withEditingTransport((transport) async {
      String? selected;
      final granted = await frb.runSelectedEditingAuthorization(
        selection: selection,
        expectedRevision: expectedRevision == null ? null : BigInt.from(expectedRevision),
        session: session == null ? null : _identity(session),
        select: (id) => transport<frb.BridgeSelectedEditingScope?>(() async {
          selected = id;
          final scope = await access.select(id, session);
          return editingScopeReceipt(scope);
        }),
        adopt: (ticket, receipt) async =>
            await transport(() => access.adopt(selected!, ticket, receipt)) ??
            false,
        close: (registration, complete) async =>
            await transport(() async {
              final acknowledged = await access.close(
                registration.toInt(),
                complete: complete,
              );
              // For withdrawal, both boolean replies confirm the matching native
              // scope is absent. Claim must be positively acknowledged.
              return !complete || acknowledged;
            }) ??
            false,
        isCurrent: isCurrent,
      );
      return granted;
    });

typedef _EditingTransport = Future<T?> Function<T>(Future<T> Function());

Future<T> _withEditingTransport<T>(
  Future<T> Function(_EditingTransport) execute,
) async {
  Object? callbackFailure;
  Future<R?> transport<R>(Future<R> Function() action) async {
    try {
      return await action();
    } catch (error) {
      callbackFailure ??= error;
      return null;
    }
  }

  T result;
  try {
    result = await execute(transport);
  } on frb.BridgeEditingAuthorizationError catch (error) {
    throw _editingTransportError(error, callbackFailure);
  }
  final failure = callbackFailure;
  if (failure is UnimplementedError || failure is PlatformException)
    throw failure!;
  if (failure != null) throw _uncertain();
  return result;
}

Object _editingTransportError(
  frb.BridgeEditingAuthorizationError error,
  Object? callbackFailure,
) =>
    switch (error) {
      frb.BridgeEditingAuthorizationError.commitUncertain ||
      frb.BridgeEditingAuthorizationError.invalidHandle ||
      frb.BridgeEditingAuthorizationError.locked ||
      frb.BridgeEditingAuthorizationError.staleEpoch =>
        _editingError(error),
      _ when callbackFailure is UnimplementedError ||
          callbackFailure is PlatformException =>
        callbackFailure!,
      _ when callbackFailure != null => _uncertain(),
      _ => _editingError(error),
    };

PlatformException _editingError(frb.BridgeEditingAuthorizationError error) =>
    switch (error) {
      frb.BridgeEditingAuthorizationError.invalidArgument => PlatformException(
          code: 'core_1',
          message: '文件授权信息无效，请重新打开密码库',
        ),
      frb.BridgeEditingAuthorizationError.invalidHandle ||
      frb.BridgeEditingAuthorizationError.locked ||
      frb.BridgeEditingAuthorizationError.staleEpoch =>
        _stale(),
      frb.BridgeEditingAuthorizationError.conflict => PlatformException(
          code: 'core_10',
          message: '文件或密码库状态已改变，请重新打开核对；保留的修改不会被清空',
        ),
      frb.BridgeEditingAuthorizationError.externalModification => PlatformException(
          code: 'external_modification',
          message: '密码库文件已改变，请重新打开核对。保留的修改不会被清空。',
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
}) =>
    _withEditingTransport((transport) => frb.runDocumentEditingAuthorization(
          session: _identity(session),
          source: BigInt.from(source > 0 ? source : 0),
          editable: session.editable,
          open: () => transport(() async {
            try {
              return BigInt.from(await access.openRestoreScope(
                session.selection,
                BigInt.from(session.host),
                BigInt.from(source),
              ));
            } on MissingPluginException {
              // TODO: Register the document writer scope when bringing up a new host.
              throw UnimplementedError(
                'Document writer scope is not registered for this host',
              );
            }
          }),
          close: (registration) async =>
              await transport(() async {
                await access.closeRestoreScope(
                    BigInt.from(session.host), registration.toInt());
                return true;
              }) ??
              false,
          isCurrent: isCurrent,
        ));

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
    throw _editingTransportError(error, callbackFailure);
  }
}
