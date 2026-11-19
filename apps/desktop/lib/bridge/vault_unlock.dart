import 'package:flutter/services.dart';

import '../src/rust/api.dart' as frb;
import '../platform/document_files.dart'
    show DocumentEditingAccess, DocumentRestoreAccess;
import '../platform/vault_unlock_access.dart';
import 'editing_authorization.dart';
import 'editing_state.dart';
import 'quick_unlock.dart' show quickUnlockError;

const invalidVaultPassword = '无法解锁，请检查主密码。';

PlatformException? vaultAuthenticationFailure(Object error) => switch (error) {
  frb.BridgeUnlockError.authenticationFailed ||
  frb.BridgeReadError.authenticationFailed => PlatformException(
    code: 'core_5',
    message: invalidVaultPassword,
  ),
  frb.BridgeUnlockError.unsupportedFormat ||
  frb.BridgeReadError.unsupportedFormat => PlatformException(
    code: 'core_7',
    message: '当前版本暂不支持此密码库，请使用其他客户端检查格式',
  ),
  frb.BridgeUnlockError.resourceLimit || frb.BridgeReadError.resourceLimit =>
    PlatformException(code: 'core_9', message: '密码库超出当前安全处理范围，请使用其他客户端检查配置'),
  frb.BridgeUnlockError.invalidDatabase ||
  frb.BridgeReadError.invalidDatabase => PlatformException(
    code: 'core_6',
    message: '无法读取密码库，请检查文件是否完整',
  ),
  frb.BridgeUnlockError.invalidKeyFile || frb.BridgeReadError.invalidKeyFile =>
    PlatformException(code: 'core_12', message: '此密码库可能需要当前版本不支持的解锁凭据'),
  _ => null,
};

const _maximum = 0x7fffffffffffffff;
final _maximumHandle = BigInt.from(_maximum);

/// The platform supplies file authority; the workspace sees a verified Rust session.
class VaultUnlockReceipt {
  const VaultUnlockReceipt(
    this.session, {
    this.vaultName,
    this.verifiedUnlock,
    this.writer,
    this.authority,
  });

  final BridgeUnlockState session;
  final frb.BridgeVaultUnlock? verifiedUnlock;
  final String? vaultName;
  final int? writer, authority;
}

frb.BridgeVaultUnlock recoveredVaultUnlock(frb.BridgeRecoveryUnlock receipt) =>
    frb.BridgeVaultUnlock(
      host: receipt.host,
      source: receipt.source,
      sessionHandle: receipt.sessionHandle,
      epoch: receipt.epoch,
      editable: true,
      vaultName: receipt.vaultName,
    );

typedef VerifiedRecoveryAuthority = ({BigInt writer, BigInt authority});

bool _validUnlockHandle(BigInt value) =>
    value > BigInt.zero && value <= _maximumHandle;

VerifiedRecoveryAuthority verifyRecoveryAuthority(
  frb.BridgeRecoveryUnlock receipt, {
  required BigInt registration,
}) {
  if (receipt.registration != registration ||
      !_validUnlockHandle(registration) ||
      !_validUnlockHandle(receipt.writer) ||
      !_validUnlockHandle(receipt.authority)) {
    throw PlatformException(code: 'invalid', message: '解锁结果无效，请重试');
  }
  return (writer: receipt.writer, authority: receipt.authority);
}

BridgeUnlockState verifyVaultUnlockSession(
  frb.BridgeVaultUnlock receipt, {
  required BigInt host,
  required BigInt source,
  required String selection,
  required bool requestEditable,
}) {
  if (!_matchesUnlockReceipt(receipt, host, source) ||
      !_validUnlockHandle(receipt.sessionHandle) ||
      !_validUnlockHandle(receipt.epoch) ||
      (receipt.editable && !requestEditable)) {
    throw PlatformException(code: 'invalid', message: '解锁结果无效，请重试');
  }
  return BridgeUnlockState(
    host: host.toInt(),
    handle: receipt.sessionHandle.toInt(),
    epoch: receipt.epoch.toInt(),
    editable: receipt.editable,
    selection: selection,
  );
}

bool _matchesUnlockReceipt(
  frb.BridgeVaultUnlock receipt,
  BigInt host,
  BigInt source,
) =>
    receipt.host == host &&
    receipt.source == source &&
    receipt.sessionHandle > BigInt.zero &&
    receipt.epoch > BigInt.zero;

PlatformException _staleUnlock() =>
    PlatformException(code: 'core_4', message: '解锁操作已失效，请重试');

PlatformException _unlockFailure() =>
    PlatformException(code: 'unlock', message: '无法解锁密码库，请重试');

Future<frb.BridgeRecoveryUnlock> authenticateSubmittedSave({
  required BigInt host,
  required BigInt source,
  required BigInt registration,
  required String password,
  required bool Function() isCurrent,
}) async {
  if (!isCurrent()) throw _staleUnlock();
  if (!_validUnlockHandle(host) ||
      !_validUnlockHandle(source) ||
      !_validUnlockHandle(registration)) {
    throw PlatformException(code: 'invalid', message: '无法确认密码库恢复目录授权。');
  }
  try {
    return await frb.restoreVault(
      hostHandle: host,
      sourceHandle: source,
      registration: registration,
      password: password,
    );
  } on frb.BridgeRecoveryUnlockError catch (error) {
    throw _recoveryUnlockError(error);
  }
}

/// Map authentication failures consistently for both file authorities.
Future<frb.BridgeVaultUnlock> _authenticatePassword(
  Future<frb.BridgeVaultUnlock> Function() authenticate,
) async {
  try {
    return await authenticate();
  } on UnimplementedError {
    rethrow;
  } on PlatformException {
    rethrow;
  } catch (error) {
    throw vaultAuthenticationFailure(error) ??
        switch (error) {
          frb.BridgeUnlockError.locked ||
          frb.BridgeReadError.locked ||
          frb.BridgeUnlockError.staleEpoch ||
          frb.BridgeReadError.staleEpoch ||
          frb.BridgeUnlockError.invalidHandle ||
          frb.BridgeReadError.invalidHandle ||
          frb.BridgeUnlockError.conflict ||
          frb.BridgeReadError.conflict ||
          frb.BridgeUnlockError.notFound ||
          frb.BridgeReadError.notFound => _staleUnlock(),
          _ => _unlockFailure(),
        };
  }
}

/// Document authentication uses the shared Rust attempt and exact receipt.
Future<VaultUnlockReceipt> unlockDocumentVault({
  required BigInt host,
  required BigInt source,
  required String selection,
  required String? password,
  required DocumentEditingAccess? editingAccess,
  required bool Function() isCurrent,
}) async {
  BigInt? attempt;
  Future<void> close() async {
    final value = attempt;
    if (value != null) {
      frb.closeUnlockAttempt(
        hostHandle: host,
        sourceHandle: source,
        attempt: value,
      );
      attempt = null;
    }
  }

  return _completeVaultUnlock(
    selection: selection,
    isCurrent: isCurrent,
    prepare: (ticket) async {
      attempt = frb.prepareUnlockAttempt(
        hostHandle: host,
        sourceHandle: source,
      );
      return frb.BridgeUnlockPreparation(
        host: host,
        source: source,
        selection: selection,
        ticket: ticket,
        requestEditable: editingAccess != null,
        canAuthorize: editingAccess != null,
        unlockAttempt: attempt,
      );
    },
    cancelPreparation: (_) => close(),
    authenticate: (scope) async => (
      unlock: password == null
          ? await frb.quickUnlockVault(
              hostHandle: host,
              sourceHandle: source,
              unlockAttempt: scope.unlockAttempt!,
              requestEditable: scope.requestEditable,
            )
          : await _unlockWithPassword(
              host, source, scope.unlockAttempt!, password, scope.requestEditable,
            ),
      recovered: null,
    ),
    authorizeWriter: editingAccess == null
        ? null
        : (session) => authorizeDocumentEditing(
            access: editingAccess,
            session: session,
            source: source.toInt(),
            isCurrent: isCurrent,
          ),
    handoff: (_, __) async => true,
    close: close,
  );
}

Future<VaultUnlockReceipt> unlockRecoveredDocument({
  required BigInt host,
  required BigInt source,
  required String selection,
  required String password,
  required DocumentRestoreAccess access,
  required bool Function() isCurrent,
}) async {
  int? registration;
  Future<void> close() async {
    final value = registration;
    if (value != null) {
      await access.closeRestoreScope(host, value);
      registration = null;
    }
  }

  return _completeVaultUnlock(
    selection: selection,
    isCurrent: isCurrent,
    prepare: (ticket) async {
      registration = await access.openRestoreScope(selection, host, source);
      return frb.BridgeUnlockPreparation(
        host: host,
        source: source,
        selection: selection,
        ticket: ticket,
        requestEditable: true,
        canAuthorize: false,
        recoveryRegistration: BigInt.from(registration!),
      );
    },
    cancelPreparation: (_) => close(),
    authenticate: (scope) => _recoverWithPassword(
      host,
      source,
      scope.recoveryRegistration!,
      password,
      isCurrent,
    ),
    handoff: (_, __) async => true,
    close: close,
  );
}

Future<frb.BridgeVaultUnlock> _unlockWithPassword(
  BigInt host,
  BigInt source,
  BigInt attempt,
  String password,
  bool requestEditable,
) => _authenticatePassword(
  () => frb.unlockVault(
    hostHandle: host,
    sourceHandle: source,
    unlockAttempt: attempt,
    password: password,
    requestEditable: requestEditable,
  ),
);

Future<_UnlockAuthentication> _recoverWithPassword(
  BigInt host,
  BigInt source,
  BigInt registration,
  String password,
  bool Function() isCurrent,
) async {
  final restored = await authenticateSubmittedSave(
    host: host,
    source: source,
    registration: registration,
    password: password,
    isCurrent: isCurrent,
  );
  return (unlock: recoveredVaultUnlock(restored), recovered: restored);
}

Future<VaultUnlockReceipt> unlockVaultWithPassword({
  required VaultUnlockAccess access,
  required String? selection,
  required String password,
  required bool Function() isCurrent,
}) => _unlockScopedVault<OrdinaryUnlockScope>(
  access: access,
  selection: selection,
  isCurrent: isCurrent,
  prepare: access.prepareOrdinary,
  cancelPreparation: access.cancelOrdinaryPreparation,
  authenticate: (scope, host, source) async => (
    unlock: await _unlockWithPassword(
      host,
      source,
      BigInt.from(scope.unlockAttempt),
      password,
      scope.requestEditable,
    ),
    recovered: null,
  ),
);

Future<VaultUnlockReceipt> unlockVaultWithBiometrics({
  required VaultUnlockAccess access,
  required String? selection,
  required bool Function() isCurrent,
}) => _unlockScopedVault<OrdinaryUnlockScope>(
  access: access,
  selection: selection,
  isCurrent: isCurrent,
  prepare: access.prepareOrdinary,
  cancelPreparation: access.cancelOrdinaryPreparation,
  authenticate: (scope, host, source) async => (
    unlock: await frb.quickUnlockVault(
      hostHandle: host,
      sourceHandle: source,
      unlockAttempt: BigInt.from(scope.unlockAttempt),
      requestEditable: scope.requestEditable,
    ),
    recovered: null,
  ),
);

Future<VaultUnlockReceipt> unlockVaultForRecovery({
  required VaultUnlockAccess access,
  required String? selection,
  required String password,
  required bool Function() isCurrent,
}) => _unlockScopedVault<RecoveryUnlockScope>(
  access: access,
  selection: selection,
  isCurrent: isCurrent,
  prepare: access.prepareRecovery,
  cancelPreparation: access.cancelRecoveryPreparation,
  authenticate: (scope, host, source) => _recoverWithPassword(
    host,
    source,
    BigInt.from(scope.registration),
    password,
    isCurrent,
  ),
);

typedef _UnlockAuthentication = ({
  frb.BridgeVaultUnlock unlock,
  frb.BridgeRecoveryUnlock? recovered,
});

/// The platform supplies file capabilities; Rust authenticates and owns sessions.
Future<VaultUnlockReceipt> _unlockScopedVault<S extends VaultUnlockScope>({
  required VaultUnlockAccess access,
  required String? selection,
  required bool Function() isCurrent,
  required Future<S> Function(String, String) prepare,
  required Future<void> Function({
    required String selection,
    required String ticket,
  })
  cancelPreparation,
  required Future<_UnlockAuthentication> Function(S, BigInt, BigInt)
  authenticate,
}) async {
  if (selection == null) throw _staleUnlock();
  late S scope;
  return _completeVaultUnlock(
    selection: selection,
    isCurrent: isCurrent,
    prepare: (ticket) async {
      scope = await prepare(selection, ticket);
      final ordinary = scope is OrdinaryUnlockScope
          ? scope as OrdinaryUnlockScope
          : null;
      return frb.BridgeUnlockPreparation(
        host: BigInt.from(scope.host),
        source: BigInt.from(scope.source),
        selection: scope.selection,
        ticket: scope.ticket,
        requestEditable: scope.requestEditable,
        canAuthorize: ordinary?.existingGrantRegistration != null,
        unlockAttempt: ordinary == null
            ? null
            : BigInt.from(ordinary.unlockAttempt),
        recoveryRegistration: scope is RecoveryUnlockScope
            ? BigInt.from((scope as RecoveryUnlockScope).registration)
            : null,
      );
    },
    cancelPreparation: (ticket) =>
        cancelPreparation(selection: selection, ticket: ticket),
    authenticate: (prepared) =>
        authenticate(scope, prepared.host, prepared.source),
    authorizeWriter: (session) {
      final ordinary = scope as OrdinaryUnlockScope;
      return authorizeUnlockVaultEditing(
        adopt: (receipt) => access.adoptWriter(receipt, scope: ordinary),
        session: session,
        source: ordinary.source,
        registration: ordinary.existingGrantRegistration!,
        ticket: ordinary.ticket,
        isCurrent: isCurrent,
      );
    },
    handoff: (receipt, authentication) {
      final grant = authentication.writer;
      return access.activate(
        receipt,
        scope: scope,
        writeGrant: grant == null
            ? null
            : (
                writer: grant.writer.toInt(),
                authority: grant.authority.toInt(),
              ),
      );
    },
    close: () => access.endScope(scope),
    presentation: (access: access, selection: selection),
  );
}

/// Transfer one verified Rust receipt and always close the exact file lease.
/// Native observers may be installed while Rust still owns the provisional token.
Future<VaultUnlockReceipt> _completeVaultUnlock({
  required String selection,
  required bool Function() isCurrent,
  required Future<frb.BridgeUnlockPreparation> Function(String) prepare,
  required Future<void> Function(String) cancelPreparation,
  required Future<_UnlockAuthentication> Function(frb.BridgeUnlockPreparation)
  authenticate,
  Future<frb.BridgeEditingAuthorization> Function(BridgeUnlockState)?
  authorizeWriter,
  required Future<bool> Function(
    frb.BridgeVaultUnlock,
    ({frb.BridgeRecoveryUnlock? recovered, VerifiedRecoveryAuthority? writer}),
  )
  handoff,
  required Future<void> Function() close,
  ({VaultUnlockAccess access, String selection})? presentation,
}) async {
  Object? callbackFailure;
  frb.BridgeVaultUnlock? presentationReceipt;
  frb.BridgeUnlockPreparation? preparedScope;
  var completed = false;
  Future<T> transport<T>(Future<T> Function() action, T failed) async {
    try {
      return await action();
    } catch (error) {
      callbackFailure ??= error;
      return failed;
    }
  }

  try {
    final result = await frb.runUnlockHandoff(
      selection: selection,
      prepare: (ticket) => transport<frb.BridgeUnlockPreparation?>(() async {
        return preparedScope = await prepare(ticket);
      }, null),
      cancelPreparation: (ticket) => transport(() async {
        await cancelPreparation(ticket);
        return true;
      }, false),
      isCurrent: () async => isCurrent(),
      authenticate: (scope) => transport(() async {
        final value = await authenticate(scope);
        presentationReceipt = value.unlock;
        return frb.BridgeUnlockAuthentication(
          unlock: value.unlock,
          recovery: value.recovered,
        );
      }, const frb.BridgeUnlockAuthentication()),
      authorize: (value) => transport<frb.BridgeEditingAuthorization?>(
        () => authorizeWriter!(
          BridgeUnlockState(
            host: value.host.toInt(),
            handle: value.sessionHandle.toInt(),
            epoch: value.epoch.toInt(),
            editable: value.editable,
            selection: selection,
          ),
        ),
        null,
      ),
      handoff: (value, recovery) => transport(
        () => handoff(value.unlock, (
          recovered: recovery,
          writer: value.writer == null
              ? null
              : (
                  writer: value.writer!,
                  authority: recovery?.authority ?? value.authority!,
                ),
        )),
        false,
      ),
      close: () => transport(() async {
        await close();
        return true;
      }, false),
    );
    completed = true;
    return VaultUnlockReceipt(
      BridgeUnlockState(
        host: result.unlock.host.toInt(),
        handle: result.unlock.sessionHandle.toInt(),
        epoch: result.unlock.epoch.toInt(),
        editable: result.unlock.editable,
        selection: selection,
      ),
      verifiedUnlock: result.unlock,
      vaultName: result.unlock.vaultName,
      writer: result.writer?.toInt(),
      authority: result.authority?.toInt(),
    );
  } catch (error) {
    if (error == frb.BridgeReadError.retirementUnconfirmed) {
      throw PlatformException(
        code: 'unlock_retirement_unconfirmed',
        message: '无法确认解锁操作已结束，请关闭后重新打开密码库。',
      );
    }
    final failure = callbackFailure ?? error;
    if (failure is frb.BridgeQuickUnlockError) throw quickUnlockError(failure);
    if (failure is frb.BridgeUnlockError) {
      throw vaultAuthenticationFailure(failure) ?? _staleUnlock();
    }
    if (failure is UnimplementedError || failure is PlatformException)
      throw failure;
    if (failure == frb.BridgeReadError.staleEpoch) throw _staleUnlock();
    throw _unlockFailure();
  } finally {
    // Only clear this presentation. Rust has retired the exact business result.
    final value = presentationReceipt;
    final prepared = preparedScope;
    if (!completed &&
        presentation != null &&
        value != null &&
        prepared != null &&
        _matchesUnlockReceipt(value, prepared.host, prepared.source)) {
      await revokePlatformVaultUnlock(
        presentation.access,
        VaultUnlockReceipt(
          BridgeUnlockState(
            host: prepared.host.toInt(),
            handle: value.sessionHandle.toInt(),
            epoch: value.epoch.toInt(),
            editable: value.editable,
            selection: selection,
          ),
        ),
      );
    }
  }
}

/// Retire the exact Rust result before clearing its platform presentation.
Future<void> abandonVaultUnlockReceipt(
  VaultUnlockReceipt result, {
  Future<void> Function(VaultUnlockReceipt)? revokePresentation,
}) async {
  final session = result.session;
  final writer = result.writer, authority = result.authority;
  try {
    await _abandonRustUnlock(
      host: BigInt.from(session.host),
      handle: BigInt.from(session.handle),
      epoch: BigInt.from(session.epoch),
      writer: writer == null ? null : BigInt.from(writer),
      authority: authority == null ? null : BigInt.from(authority),
    );
  } finally {
    if (revokePresentation != null) await revokePresentation(result);
  }
}

/// Retire only the session returned for the expected Rust host and source.
Future<void> abandonUnpublishedUnlock(
  frb.BridgeVaultUnlock receipt, {
  required BigInt host,
  required BigInt source,
  BigInt? verifiedWriter,
  BigInt? verifiedAuthority,
  ({VaultUnlockAccess access, String selection})? presentation,
}) async {
  if (!_matchesUnlockReceipt(receipt, host, source)) return;
  if (presentation != null &&
      receipt.sessionHandle <= _maximumHandle &&
      receipt.epoch <= _maximumHandle) {
    await abandonVaultUnlockReceipt(
      VaultUnlockReceipt(
        BridgeUnlockState(
          selection: presentation.selection,
          host: host.toInt(),
          handle: receipt.sessionHandle.toInt(),
          epoch: receipt.epoch.toInt(),
          editable: receipt.editable,
        ),
        writer: verifiedWriter?.toInt(),
        authority: verifiedAuthority?.toInt(),
      ),
      revokePresentation: (result) =>
          revokePlatformVaultUnlock(presentation.access, result),
    );
    return;
  }
  await _abandonRustUnlock(
    host: host,
    handle: receipt.sessionHandle,
    epoch: receipt.epoch,
    writer: verifiedWriter,
    authority: verifiedAuthority,
  );
}

Future<void> revokePlatformVaultUnlock(
  VaultUnlockAccess access,
  VaultUnlockReceipt result,
) async {
  try {
    await access.revoke(result.session);
  } on Exception {
    throw _revocationUnconfirmed();
  }
}

PlatformException _revocationUnconfirmed() => PlatformException(
  code: 'vault_revocation_unconfirmed',
  message: '无法确认解锁授权已撤销，请重新打开应用。',
);

Future<void> _abandonRustUnlock({
  required BigInt host,
  required BigInt handle,
  required BigInt epoch,
  BigInt? writer,
  BigInt? authority,
}) async {
  try {
    await frb.retireUnlockResult(
      hostHandle: host,
      sessionHandle: handle,
      epoch: epoch,
      writer: writer,
      authority: authority,
    );
  } on UnimplementedError {
    rethrow;
  } catch (_) {
    throw _revocationUnconfirmed();
  }
}

PlatformException _recoveryUnlockError(frb.BridgeRecoveryUnlockError error) =>
    switch (error) {
      frb.BridgeRecoveryUnlockError.conflict => PlatformException(
        code: 'core_10',
        message: '密码库文件已改变，保留的修改尚未写入原文件。',
      ),
      frb.BridgeRecoveryUnlockError.authenticationFailed => PlatformException(
        code: 'core_5',
        message: '无法用该主密码打开上次修改，请使用最后一次设置的主密码',
      ),
      frb.BridgeRecoveryUnlockError.resourceLimit => PlatformException(
        code: 'core_9',
        message: '上次修改超出当前可处理范围',
      ),
      frb.BridgeRecoveryUnlockError.storageUnavailable => PlatformException(
        code: 'core_13',
        message: '无法读取上次修改，请检查磁盘空间和权限后重试',
      ),
      frb.BridgeRecoveryUnlockError.commitUncertain => PlatformException(
        code: 'core_15',
        message: '暂时无法确认恢复结果，请关闭后重新打开密码库核对',
      ),
      frb.BridgeRecoveryUnlockError.unsupportedFormat => PlatformException(
        code: 'core_7',
        message: '当前版本暂不支持此恢复记录',
      ),
      frb.BridgeRecoveryUnlockError.invalidDatabase => PlatformException(
        code: 'core_6',
        message: '恢复记录无法读取，请检查文件完整性',
      ),
      frb.BridgeRecoveryUnlockError.notFound => PlatformException(
        code: 'core_11',
        message: '未找到可恢复的修改，请重新打开密码库',
      ),
      frb.BridgeRecoveryUnlockError.recoveryRequired => PlatformException(
        code: 'core_14',
        message: '恢复状态已改变，请重新打开密码库核对',
      ),
      frb.BridgeRecoveryUnlockError.internal ||
      frb.BridgeRecoveryUnlockError.invalidKeyFile ||
      frb.BridgeRecoveryUnlockError.invalidArgument => PlatformException(
        code: 'unlock',
        message: '无法恢复密码库，请重新打开后重试',
      ),
      _ => PlatformException(code: 'core_4', message: '解锁操作已失效，请重试'),
    };
