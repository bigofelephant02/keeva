import 'package:flutter/services.dart';

import '../src/rust/api.dart' as frb;
import '../platform/document_files.dart' show DocumentEditingAccess, DocumentRestoreAccess;
import '../platform/vault_unlock_access.dart';
import 'editing_authorization.dart';
import 'editing_state.dart';
import 'quick_unlock.dart' show quickUnlockError;

const invalidVaultPassword = '无法解锁，请检查主密码。';

PlatformException? vaultAuthenticationFailure(Object error) => switch (error) {
  frb.BridgeUnlockError.authenticationFailed ||
  frb.BridgeReadError.authenticationFailed => PlatformException(
    code: 'core_5', message: invalidVaultPassword,
  ),
  frb.BridgeUnlockError.unsupportedFormat ||
  frb.BridgeReadError.unsupportedFormat => PlatformException(
    code: 'core_7',
    message: '当前版本暂不支持此密码库，请使用其他客户端检查格式',
  ),
  frb.BridgeUnlockError.resourceLimit ||
  frb.BridgeReadError.resourceLimit => PlatformException(
    code: 'core_9',
    message: '密码库超出当前安全处理范围，请使用其他客户端检查配置',
  ),
  frb.BridgeUnlockError.invalidDatabase ||
  frb.BridgeReadError.invalidDatabase => PlatformException(
    code: 'core_6',
    message: '无法读取密码库，请检查文件是否完整',
  ),
  frb.BridgeUnlockError.invalidKeyFile ||
  frb.BridgeReadError.invalidKeyFile => PlatformException(
    code: 'core_12',
    message: '此密码库可能需要当前版本不支持的解锁凭据',
  ),
  _ => null,
};

const _maximum = 0x7fffffffffffffff;
final _maximumHandle = BigInt.from(_maximum);

/// The platform supplies file authority; the workspace sees a verified Rust session.
class VaultUnlockReceipt {
  const VaultUnlockReceipt(this.session, {this.vaultName, this.writer, this.authority});

  final BridgeUnlockState session;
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
    throw vaultAuthenticationFailure(error) ?? switch (error) {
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

/// Both source adapters use the same Rust password attempt and exact receipt.
Future<VaultUnlockReceipt> unlockDocumentVault({
  required BigInt host,
  required BigInt source,
  required String selection,
  required String password,
  required DocumentEditingAccess? editingAccess,
  required bool Function() isCurrent,
}) async {
  if (!isCurrent()) throw _staleUnlock();
  final attempt = frb.prepareUnlockAttempt(hostHandle: host, sourceHandle: source);
  return _completeVaultUnlock(
    host: host,
    source: source,
    selection: selection,
    requestEditable: editingAccess != null,
    isCurrent: isCurrent,
    authenticate: () async => (
      unlock: await _unlockWithPassword(host, source, attempt, password, editingAccess != null),
      verifyRecovery: null,
      recovered: null,
    ),
    authorizeWriter: editingAccess == null ? null : (session) => authorizeDocumentEditing(
      access: editingAccess, session: session, source: source.toInt(), isCurrent: isCurrent,
    ),
    handoff: (receipt, _) async {
      frb.claimUnlockAttempt(
        hostHandle: host,
        sourceHandle: source,
        attempt: attempt,
        sessionHandle: receipt.sessionHandle,
        epoch: receipt.epoch,
      );
      return true;
    },
    close: () async => frb.closeUnlockAttempt(
      hostHandle: host, sourceHandle: source, attempt: attempt,
    ),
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
  if (!isCurrent()) throw _staleUnlock();
  final registration = await access.openRestoreScope(selection, host, source);
  return _completeVaultUnlock(
    host: host,
    source: source,
    selection: selection,
    requestEditable: true,
    isCurrent: isCurrent,
    authenticate: () async => _recoverWithPassword(
      host, source, BigInt.from(registration), password, isCurrent,
    ),
    handoff: (_, authentication) => access.claimRecovery(authentication.recovered!),
    close: () => access.closeRestoreScope(host, registration),
  );
}

Future<frb.BridgeVaultUnlock> _unlockWithPassword(
  BigInt host,
  BigInt source,
  BigInt attempt,
  String password,
  bool requestEditable,
) => _authenticatePassword(() => frb.unlockVault(
  hostHandle: host,
  sourceHandle: source,
  unlockAttempt: attempt,
  password: password,
  requestEditable: requestEditable,
));

Future<_UnlockAuthentication> _recoverWithPassword(
  BigInt host,
  BigInt source,
  BigInt registration,
  String password,
  bool Function() isCurrent,
) async {
  final restored = await authenticateSubmittedSave(
    host: host, source: source, registration: registration,
    password: password, isCurrent: isCurrent,
  );
  return (
    unlock: recoveredVaultUnlock(restored),
    verifyRecovery: () => verifyRecoveryAuthority(restored, registration: registration),
    recovered: restored,
  );
}

int _unlockAttempt = 0;

Future<VaultUnlockReceipt> unlockVaultWithPassword({
  required VaultUnlockAccess access,
  required String? selection,
  required String password,
  required bool Function() isCurrent,
}) => _unlockScopedVault<OrdinaryUnlockScope>(
  access: access, selection: selection,
  isCurrent: isCurrent,
  prepare: access.prepareOrdinary,
  cancelPreparation: access.cancelOrdinaryPreparation,
  authenticate: (scope, host, source) async => (
    unlock: await _unlockWithPassword(
      host, source, BigInt.from(scope.unlockAttempt), password, scope.requestEditable,
    ),
    verifyRecovery: null,
      recovered: null,
  ),
);

Future<VaultUnlockReceipt> unlockVaultWithBiometrics({
  required VaultUnlockAccess access,
  required String? selection,
  required bool Function() isCurrent,
}) => _unlockScopedVault<OrdinaryUnlockScope>(
  access: access, selection: selection,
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
    verifyRecovery: null,
      recovered: null,
  ),
);

Future<VaultUnlockReceipt> unlockVaultForRecovery({
  required VaultUnlockAccess access,
  required String? selection,
  required String password,
  required bool Function() isCurrent,
}) => _unlockScopedVault<RecoveryUnlockScope>(
  access: access, selection: selection,
  isCurrent: isCurrent,
  prepare: access.prepareRecovery,
  cancelPreparation: access.cancelRecoveryPreparation,
  authenticate: (scope, host, source) => _recoverWithPassword(
    host, source, BigInt.from(scope.registration), password, isCurrent,
  ),
);

typedef _UnlockAuthentication = ({
  frb.BridgeVaultUnlock unlock,
  VerifiedRecoveryAuthority Function()? verifyRecovery,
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
  }) cancelPreparation,
  required Future<_UnlockAuthentication> Function(S, BigInt, BigInt) authenticate,
}) async {
  if (!isCurrent() || selection == null || _unlockAttempt == _maximum) {
    throw _staleUnlock();
  }
  final attempt = 'vault-unlock-${++_unlockAttempt}';
  final S scope;
  try {
    scope = await prepare(selection, attempt);
  } catch (failure) {
    try {
      await cancelPreparation(selection: selection, ticket: attempt);
    } on Exception {
      if (failure is! UnimplementedError) rethrow;
    } on UnimplementedError {
      if (failure is! UnimplementedError) rethrow;
    }
    if (failure is UnimplementedError || failure is PlatformException) rethrow;
    throw PlatformException(code: 'unlock', message: '无法准备解锁，请重新打开密码库');
  }
  final scopeMatches = scope.selection == selection && scope.ticket == attempt;
  if (!scopeMatches) {
    await cancelPreparation(selection: selection, ticket: attempt);
    throw _staleUnlock();
  }
  final ordinary = scope is OrdinaryUnlockScope ? scope : null;
  final registration = ordinary?.existingGrantRegistration;
  final host = BigInt.from(scope.host), source = BigInt.from(scope.source);
  return _completeVaultUnlock(
    host: host,
    source: source,
    selection: selection,
    requestEditable: scope.requestEditable,
    isCurrent: isCurrent,
    authenticate: () => authenticate(scope, host, source),
    authorizeWriter: ordinary == null || registration == null ? null : (session) =>
        authorizeUnlockVaultEditing(
          adopt: (receipt) => access.adoptWriter(receipt, scope: ordinary),
          session: session, source: ordinary.source, registration: registration,
          ticket: ordinary.ticket, isCurrent: isCurrent,
        ),
    handoff: (receipt, authentication) {
      final grant = authentication.writer;
      return access.activate(
        receipt, scope: scope,
        writeGrant: grant == null
            ? null
            : (writer: grant.writer.toInt(), authority: grant.authority.toInt()),
      );
    },
    close: () => access.endScope(scope),
    presentation: (access: access, selection: selection),
  );
}

/// Transfer one verified Rust receipt and always close the exact file lease.
/// Native observers may be installed while Rust still owns the provisional token.
Future<VaultUnlockReceipt> _completeVaultUnlock({
  required BigInt host,
  required BigInt source,
  required String selection,
  required bool requestEditable,
  required bool Function() isCurrent,
  required Future<_UnlockAuthentication> Function() authenticate,
  Future<frb.BridgeEditingAuthorization> Function(BridgeUnlockState)? authorizeWriter,
  required Future<bool> Function(
    frb.BridgeVaultUnlock,
    ({frb.BridgeRecoveryUnlock? recovered, VerifiedRecoveryAuthority? writer}),
  ) handoff,
  required Future<void> Function() close,
  ({VaultUnlockAccess access, String selection})? presentation,
}) async {
  frb.BridgeVaultUnlock? unlocked;
  VerifiedRecoveryAuthority? recoveryAuthority;
  frb.BridgeEditingAuthorization? ordinaryWriter;
  var published = false, scopeEndRequested = false;
  try {
    if (!isCurrent()) throw _staleUnlock();
    final authentication = await authenticate();
    unlocked = authentication.unlock;
    recoveryAuthority = authentication.verifyRecovery?.call();
    final session = verifyVaultUnlockSession(
      unlocked, host: host, source: source, selection: selection,
      requestEditable: requestEditable,
    );
    if (!isCurrent()) throw _staleUnlock();
    if (session.editable && authorizeWriter != null) {
      ordinaryWriter = await authorizeWriter(session);
      if (!isCurrent()) throw _staleUnlock();
    }
    final writer = recoveryAuthority ?? (ordinaryWriter == null
        ? null
        : (writer: ordinaryWriter.writer, authority: ordinaryWriter.authority));
    if (!await handoff(unlocked, (recovered: authentication.recovered, writer: writer)) ||
        !isCurrent()) throw _staleUnlock();
    scopeEndRequested = true;
    await close();
    if (!isCurrent()) throw _staleUnlock();
    published = true;
    return VaultUnlockReceipt(
      session,
      vaultName: unlocked.vaultName,
      writer: writer?.writer.toInt(),
      authority: ordinaryWriter?.authority.toInt(),
    );
  } on frb.BridgeQuickUnlockError catch (error) {
    throw quickUnlockError(error);
  } on frb.BridgeUnlockError catch (error) {
    throw vaultAuthenticationFailure(error) ?? _staleUnlock();
  } on UnimplementedError {
    rethrow;
  } on PlatformException {
    rethrow;
  } catch (_) {
    throw _unlockFailure();
  } finally {
    try {
      if (!published && ordinaryWriter != null) {
        await abandonUnlockVaultEditing(
          host: ordinaryWriter.host,
          handle: ordinaryWriter.sessionHandle,
          epoch: ordinaryWriter.epoch,
          writer: ordinaryWriter.writer,
          authority: ordinaryWriter.authority,
        );
      }
    } finally {
      try {
        if (!scopeEndRequested) await close();
      } finally {
        if (!published && unlocked != null) {
          await abandonUnpublishedUnlock(
            unlocked,
            host: host,
            source: source,
            verifiedWriter: recoveryAuthority?.writer,
            presentation: presentation,
          );
        }
      }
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
      revokePresentation: (result) => revokePlatformVaultUnlock(presentation.access, result),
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
    if (writer != null && authority != null) {
      await abandonUnlockVaultEditing(
        host: host,
        handle: handle,
        epoch: epoch,
        writer: writer,
        authority: authority,
      );
    } else if (writer != null) {
      try {
        await frb.abandonRecoveryUnlock(
          hostHandle: host,
          sessionHandle: handle,
          epoch: epoch,
          writer: writer,
        );
      } on UnimplementedError {
        rethrow;
      } on frb.BridgeRecoveryUnlockError catch (failure) {
        if (!const {
          frb.BridgeRecoveryUnlockError.invalidHandle,
          frb.BridgeRecoveryUnlockError.locked,
          frb.BridgeRecoveryUnlockError.staleEpoch,
        }.contains(failure)) throw _revocationUnconfirmed();
      } catch (_) {
        throw _revocationUnconfirmed();
      }
    }
  } finally {
    // Retire the exact session even if writer cleanup fails.
    try {
      await frb.abandonVaultUnlock(
        hostHandle: host,
        sessionHandle: handle,
        epoch: epoch,
      );
    } on UnimplementedError {
      rethrow;
    } on frb.BridgeUnlockError catch (failure) {
      if (!const {
        frb.BridgeUnlockError.invalidHandle,
        frb.BridgeUnlockError.locked,
        frb.BridgeUnlockError.staleEpoch,
      }.contains(failure)) throw _revocationUnconfirmed();
    } catch (_) {
      throw _revocationUnconfirmed();
    }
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
