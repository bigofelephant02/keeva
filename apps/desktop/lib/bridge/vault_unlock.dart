import 'package:flutter/services.dart';

import '../src/rust/api.dart' as frb;
import '../platform/document_files.dart' show DocumentEditingAccess;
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

/// Rust owns the password attempt. Hosts with an existing attempt supply its
/// registration. For a document source Rust owns registration and claim.
Future<frb.BridgeVaultUnlock> authenticateVaultPassword({
  required BigInt host,
  required BigInt source,
  required String password,
  required bool requestEditable,
  BigInt? registeredAttempt,
}) async {
  try {
    if (registeredAttempt == null) {
      return await frb.unlockDocumentSource(
        hostHandle: host,
        sourceHandle: source,
        password: password,
        requestEditable: requestEditable,
      );
    }
    return await frb.unlockVault(
      hostHandle: host,
      sourceHandle: source,
      unlockAttempt: registeredAttempt,
      password: password,
      requestEditable: requestEditable,
    );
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

/// Authenticate a document source and claim its writer before publishing it.
Future<VaultUnlockReceipt> unlockDocumentVault({
  required BigInt host,
  required BigInt source,
  required String selection,
  required String password,
  required DocumentEditingAccess? editingAccess,
  required bool Function() isCurrent,
}) async {
  if (!isCurrent()) throw _staleUnlock();
  final result = await authenticateVaultPassword(
    host: host,
    source: source,
    password: password,
    requestEditable: editingAccess != null,
  );
  frb.BridgeEditingAuthorization? authorization;
  try {
    final session = verifyVaultUnlockSession(
      result,
      host: host,
      source: source,
      selection: selection,
      requestEditable: editingAccess != null,
    );
    if (!isCurrent()) throw _staleUnlock();
    if (editingAccess != null && session.editable) {
      authorization = await authorizeDocumentEditing(
        access: editingAccess,
        session: session,
        source: source.toInt(),
        isCurrent: isCurrent,
      );
    }
    if (!isCurrent()) throw _staleUnlock();
    return VaultUnlockReceipt(
      session,
      vaultName: result.vaultName,
      writer: authorization?.writer.toInt(),
      authority: authorization?.authority.toInt(),
    );
  } catch (_) {
    await abandonUnpublishedUnlock(
      result,
      host: host,
      source: source,
      verifiedWriter: authorization?.writer,
      verifiedAuthority: authorization?.authority,
    );
    rethrow;
  }
}

int _unlockAttempt = 0;

enum _ScopedUnlockMode { password, quick, recovery }

Future<VaultUnlockReceipt> unlockVaultWithPassword({
  required VaultUnlockAccess access,
  required String? selection,
  required String password,
  required bool Function() isCurrent,
}) => _unlockScopedVault(
  access: access, selection: selection, password: password,
  isCurrent: isCurrent, mode: _ScopedUnlockMode.password,
);

Future<VaultUnlockReceipt> unlockVaultWithBiometrics({
  required VaultUnlockAccess access,
  required String? selection,
  required bool Function() isCurrent,
}) => _unlockScopedVault(
  access: access, selection: selection, password: '',
  isCurrent: isCurrent, mode: _ScopedUnlockMode.quick,
);

Future<VaultUnlockReceipt> unlockVaultForRecovery({
  required VaultUnlockAccess access,
  required String? selection,
  required String password,
  required bool Function() isCurrent,
}) => _unlockScopedVault(
  access: access, selection: selection, password: password,
  isCurrent: isCurrent, mode: _ScopedUnlockMode.recovery,
);

/// The platform supplies file capabilities; Rust authenticates and owns sessions.
Future<VaultUnlockReceipt> _unlockScopedVault({
  required VaultUnlockAccess access,
  required String? selection,
  required String password,
  required bool Function() isCurrent,
  required _ScopedUnlockMode mode,
}) async {
  if (!isCurrent() || selection == null || _unlockAttempt == _maximum) {
    throw _staleUnlock();
  }
  final restore = mode == _ScopedUnlockMode.recovery;
  final attempt = 'vault-unlock-${++_unlockAttempt}';
  final Future<VaultUnlockScope> Function(String, String) prepare =
      restore ? access.prepareRecovery : access.prepareOrdinary;
  final closeScope = restore ? access.endRecoveryScope : access.endOrdinaryScope;
  final VaultUnlockScope scope;
  try {
    scope = await prepare(selection, attempt);
  } catch (failure) {
    try {
      await closeScope(selection: selection, ticket: attempt);
    } on Exception {
      if (failure is! UnimplementedError) rethrow;
    } on UnimplementedError {
      if (failure is! UnimplementedError) rethrow;
    }
    if (failure is UnimplementedError || failure is PlatformException) rethrow;
    throw PlatformException(code: 'unlock', message: '无法准备解锁，请重新打开密码库');
  }
  frb.BridgeVaultUnlock? unlocked;
  frb.BridgeRecoveryUnlock? restored;
  VerifiedRecoveryAuthority? recoveryAuthority;
  frb.BridgeEditingAuthorization? ordinaryWriter;
  final ordinary = scope is OrdinaryUnlockScope ? scope : null;
  final recovery = scope is RecoveryUnlockScope ? scope : null;
  final ordinaryRegistration = ordinary?.existingGrantRegistration;
  final host = BigInt.from(scope.host), source = BigInt.from(scope.source);
  var published = false, scopeEndRequested = false;
  Future<void> endScope() async {
    scopeEndRequested = true;
    await closeScope(
      selection: selection,
      ticket: attempt,
      registration: restore ? recovery?.registration : ordinaryRegistration,
      registrationKnown: true,
    );
  }

  try {
    if (!isCurrent() || scope.selection != selection || scope.ticket != attempt ||
        restore != (recovery != null)) throw _staleUnlock();
    if (recovery != null) {
      final registration = BigInt.from(recovery.registration);
      restored = await authenticateSubmittedSave(
        host: host,
        source: source,
        registration: registration,
        password: password,
        isCurrent: isCurrent,
      );
      unlocked = recoveredVaultUnlock(restored);
      recoveryAuthority = verifyRecoveryAuthority(restored, registration: registration);
    } else if (ordinary != null) {
      unlocked = mode == _ScopedUnlockMode.quick
          ? await frb.quickUnlockVault(
              hostHandle: host,
              sourceHandle: source,
              unlockAttempt: BigInt.from(ordinary.unlockAttempt),
              requestEditable: ordinary.requestEditable,
            )
          : await authenticateVaultPassword(
              host: host,
              source: source,
              registeredAttempt: BigInt.from(ordinary.unlockAttempt),
              password: password,
              requestEditable: ordinary.requestEditable,
            );
    } else {
      throw _staleUnlock();
    }
    if (!isCurrent()) throw _staleUnlock();
    final session = verifyVaultUnlockSession(
      unlocked,
      host: host,
      source: source,
      selection: selection,
      requestEditable: scope.requestEditable,
    );
    if (!restore && unlocked.editable && ordinaryRegistration != null) {
      ordinaryWriter = await authorizeUnlockVaultEditing(
        adopt: (receipt) => access.adoptWriter(
          receipt,
          selection: selection,
          ticket: scope.ticket,
        ),
        session: session,
        source: unlocked.source.toInt(),
        registration: ordinaryRegistration,
        ticket: attempt,
        isCurrent: isCurrent,
      );
      if (!isCurrent()) throw _staleUnlock();
    }
    final accepted = await access.activate(
      unlocked,
      selection: selection,
      ticket: scope.ticket,
      unlockAttempt: ordinary?.unlockAttempt,
      registration: restored?.registration.toInt() ??
          (ordinaryWriter == null ? null : ordinaryRegistration),
      writer: (recoveryAuthority?.writer ?? ordinaryWriter?.writer)?.toInt(),
      authority: (recoveryAuthority?.authority ?? ordinaryWriter?.authority)?.toInt(),
    );
    if (!isCurrent()) throw _staleUnlock();
    if (accepted != true) throw _staleUnlock();
    await endScope();
    if (!isCurrent()) throw _staleUnlock();
    published = true;
    return VaultUnlockReceipt(
      session,
      vaultName: unlocked.vaultName,
      writer: (recoveryAuthority?.writer ?? ordinaryWriter?.writer)?.toInt(),
      authority: ordinaryWriter?.authority.toInt(),
    );
  } on frb.BridgeQuickUnlockError catch (error) {
    throw quickUnlockError(error);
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
        if (!scopeEndRequested) await endScope();
      } finally {
          if (!published && unlocked != null) {
            await abandonUnpublishedUnlock(
              unlocked,
              host: host,
              source: source,
              verifiedWriter: recoveryAuthority?.writer,
              presentation: (access: access, selection: selection),
            );
          }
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
