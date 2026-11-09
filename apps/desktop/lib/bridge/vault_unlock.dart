import 'package:flutter/services.dart';

import '../src/rust/api.dart' as frb;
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

BridgeUnlockState verifyVaultUnlockSession(
  frb.BridgeVaultUnlock receipt, {
  required BigInt host,
  required BigInt source,
  required String selection,
  required bool requestEditable,
}) {
  if (receipt.host != host ||
      receipt.source != source ||
      receipt.sessionHandle <= BigInt.zero ||
      receipt.sessionHandle > _maximumHandle ||
      receipt.epoch <= BigInt.zero ||
      receipt.epoch > _maximumHandle ||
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

PlatformException _staleUnlock() =>
    PlatformException(code: 'core_4', message: '解锁操作已失效，请重试');

PlatformException _unlockFailure() =>
    PlatformException(code: 'unlock', message: '无法解锁密码库，请重试');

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
  } on frb.BridgeUnlockError catch (error) {
    throw vaultAuthenticationFailure(error) ?? switch (error) {
      frb.BridgeUnlockError.locked ||
      frb.BridgeUnlockError.staleEpoch ||
      frb.BridgeUnlockError.invalidHandle ||
      frb.BridgeUnlockError.conflict ||
      frb.BridgeUnlockError.notFound => _staleUnlock(),
      _ => _unlockFailure(),
    };
  } on frb.BridgeReadError catch (error) {
    throw vaultAuthenticationFailure(error) ?? switch (error) {
      frb.BridgeReadError.locked ||
      frb.BridgeReadError.staleEpoch ||
      frb.BridgeReadError.invalidHandle ||
      frb.BridgeReadError.conflict ||
      frb.BridgeReadError.notFound => _staleUnlock(),
      _ => _unlockFailure(),
    };
  } on PlatformException {
    rethrow;
  } catch (_) {
    throw _unlockFailure();
  }
}

int _ordinaryAttempt = 0;
bool _positive(Object? value) => value is int && value > 0 && value <= _maximum;

Future<void> _endOrdinaryUnlock(
  VaultUnlockAccess access, {
  required String selection,
  required String ticket,
  int? registration,
}) async {
  try {
    await access.endScope(
      selection: selection, ticket: ticket, restoring: false, registration: registration,
    );
  } catch (_) {
    // A source/lock transition may already have closed this exact attempt.
  }
}

/// The platform supplies file capabilities; Rust authenticates and owns sessions.
Future<VaultUnlockReceipt> unlockSelectedVault({
  required VaultUnlockAccess access,
  required String? selection,
  required String password,
  required bool Function() isCurrent,
  bool restore = false,
  bool quick = false,
}) async {
  if (!isCurrent() ||
      selection == null ||
      (restore && quick) ||
      (!restore && _ordinaryAttempt == _maximum))
    throw _staleUnlock();
  final attempt = restore ? null : 'vault-unlock-${++_ordinaryAttempt}';
  Map<String, dynamic>? scope;
  try {
    scope = await access.prepare(selection, attempt);
  } on PlatformException {
    if (attempt != null)
      await _endOrdinaryUnlock(access, selection: selection, ticket: attempt);
    rethrow;
  } catch (_) {
    if (attempt != null)
      await _endOrdinaryUnlock(access, selection: selection, ticket: attempt);
    throw PlatformException(code: 'unlock', message: '无法准备解锁，请重新打开密码库');
  }
  if (!isCurrent()) {
    if (attempt != null)
      await _endOrdinaryUnlock(access, selection: selection, ticket: attempt);
    throw _staleUnlock();
  }
  if (scope == null ||
      !_positive(scope['host']) ||
      !_positive(scope['source']) ||
      scope['selection'] != selection ||
      scope['requestEditable'] is! bool ||
      scope['ticket'] is! String ||
      (scope['ticket'] as String).isEmpty ||
      (scope['ticket'] as String).length > 256 ||
      (!restore && scope['ticket'] != attempt) ||
      (!restore && !_positive(scope['unlockAttempt'])) ||
      (!restore &&
          scope['existingGrantRegistration'] != null &&
          !_positive(scope['existingGrantRegistration'])) ||
      (restore &&
          (scope['registration'] is! int ||
              (scope['registration'] as int) <= 0))) {
    if (attempt != null)
      await _endOrdinaryUnlock(access, selection: selection, ticket: attempt);
    throw PlatformException(code: 'invalid', message: '无法确认密码库文件，请重新打开');
  }
  frb.BridgeVaultUnlock? unlocked;
  frb.BridgeRecoveryUnlock? restored;
  frb.BridgeEditingAuthorization? ordinaryWriter;
  final ordinaryRegistration = restore
      ? null
      : scope['existingGrantRegistration'] as int?;
  var published = false;
  try {
    if (restore) {
      restored = await frb.restoreVault(
        hostHandle: BigInt.from(scope['host'] as int),
        sourceHandle: BigInt.from(scope['source'] as int),
        registration: BigInt.from(scope['registration'] as int),
        password: password,
      );
      unlocked = recoveredVaultUnlock(restored);
    } else if (quick) {
      unlocked = await frb.quickUnlockVault(
        hostHandle: BigInt.from(scope['host'] as int),
        sourceHandle: BigInt.from(scope['source'] as int),
        unlockAttempt: BigInt.from(scope['unlockAttempt'] as int),
        requestEditable: scope['requestEditable'] as bool,
      );
    } else {
      unlocked = await authenticateVaultPassword(
        host: BigInt.from(scope['host'] as int),
        source: BigInt.from(scope['source'] as int),
        registeredAttempt: BigInt.from(scope['unlockAttempt'] as int),
        password: password,
        requestEditable: scope['requestEditable'] as bool,
      );
    }
    if (!isCurrent()) throw _staleUnlock();
    final session = verifyVaultUnlockSession(
      unlocked,
      host: BigInt.from(scope['host'] as int),
      source: BigInt.from(scope['source'] as int),
      selection: selection,
      requestEditable: scope['requestEditable'] as bool,
    );
    if (restored != null &&
        (restored.registration != BigInt.from(scope['registration'] as int) ||
            restored.writer <= BigInt.zero ||
            restored.writer > _maximumHandle ||
            restored.authority <= BigInt.zero ||
            restored.authority > _maximumHandle)) {
      throw PlatformException(code: 'invalid', message: '解锁结果无效，请重试');
    }
    if (!restore && unlocked.editable && ordinaryRegistration != null) {
      ordinaryWriter = await authorizeUnlockVaultEditing(
        adopt: access.adoptWriter,
        session: session,
        source: unlocked.source.toInt(),
        registration: ordinaryRegistration,
        ticket: attempt!,
        isCurrent: isCurrent,
      );
      if (!isCurrent()) throw _staleUnlock();
    }
    final accepted = await access.activate({
      'selection': selection,
      'ticket': scope['ticket'],
      'host': unlocked.host.toInt(),
      'source': unlocked.source.toInt(),
      'handle': unlocked.sessionHandle.toInt(),
      'epoch': unlocked.epoch.toInt(),
      'editable': unlocked.editable,
      'vaultName': unlocked.vaultName,
      if (!restore) 'unlockAttempt': scope['unlockAttempt'],
      if (restored != null) ...{
        'registration': restored.registration.toInt(),
        'writer': restored.writer.toInt(),
        'authority': restored.authority.toInt(),
      },
      if (ordinaryWriter != null) ...{
        'registration': ordinaryRegistration,
        'writer': ordinaryWriter.writer.toInt(),
        'authority': ordinaryWriter.authority.toInt(),
      },
    });
    if (!isCurrent()) throw _staleUnlock();
    if (accepted != true) throw _staleUnlock();
    published = true;
    return VaultUnlockReceipt(
      session,
      vaultName: unlocked.vaultName,
      writer: (restored?.writer ?? ordinaryWriter?.writer)?.toInt(),
      authority: ordinaryWriter?.authority.toInt(),
    );
  } on frb.BridgeQuickUnlockError catch (error) {
    throw quickUnlockError(error);
  } on frb.BridgeRecoveryUnlockError catch (error) {
    throw recoveryUnlockError(error);
  } on PlatformException {
    rethrow;
  } catch (_) {
    throw _unlockFailure();
  } finally {
    if (!published && ordinaryWriter != null) {
      await abandonUnlockVaultEditing(
        host: ordinaryWriter.host,
        handle: ordinaryWriter.sessionHandle,
        epoch: ordinaryWriter.epoch,
        writer: ordinaryWriter.writer,
        authority: ordinaryWriter.authority,
      );
    }
    if (attempt != null) {
      await _endOrdinaryUnlock(
        access,
        selection: selection,
        ticket: attempt,
        registration: ordinaryRegistration ?? 0,
      );
    }
    if (restore) {
      try {
        await access.endScope(
          selection: selection,
          ticket: scope['ticket'] as String,
          restoring: true,
          registration: scope['registration'] as int,
        );
      } catch (_) {
        // A successful activation or later source already closed this scope.
      }
    }
    if (!published &&
        unlocked != null &&
        unlocked.host == BigInt.from(scope['host'] as int) &&
        unlocked.source == BigInt.from(scope['source'] as int) &&
        unlocked.sessionHandle > BigInt.zero &&
        unlocked.epoch > BigInt.zero) {
      if (unlocked.sessionHandle <= BigInt.from(0x7fffffffffffffff) &&
          unlocked.epoch <= BigInt.from(0x7fffffffffffffff)) {
        await revokeVaultUnlockResult(
          access,
          VaultUnlockReceipt(
            BridgeUnlockState(
              selection: selection,
              host: unlocked.host.toInt(),
              handle: unlocked.sessionHandle.toInt(),
              epoch: unlocked.epoch.toInt(),
              editable: unlocked.editable,
            ),
            writer: restored != null &&
                    restored.writer > BigInt.zero &&
                    restored.writer <= _maximumHandle
                ? restored.writer.toInt()
                : null,
          ),
        );
      } else {
        await _abandonRustUnlock(
          host: unlocked.host,
          handle: unlocked.sessionHandle,
          epoch: unlocked.epoch,
          writer: restored != null && restored.writer > BigInt.zero
              ? restored.writer
              : null,
        );
      }
    }
  }
}

/// First post-unlock queries may still fail. Revoke only this exact returned
/// session and its matching platform presentation, never a newer UI session.
Future<void> revokeVaultUnlockResult(
  VaultUnlockAccess access,
  VaultUnlockReceipt result,
) async {
  await abandonVaultUnlockReceipt(result);
  await revokePlatformVaultUnlock(access, result);
}

Future<void> abandonVaultUnlockReceipt(VaultUnlockReceipt result) {
  final session = result.session;
  final writer = result.writer, authority = result.authority;
  return _abandonRustUnlock(
    host: BigInt.from(session.host),
    handle: BigInt.from(session.handle),
    epoch: BigInt.from(session.epoch),
    writer: writer == null ? null : BigInt.from(writer),
    authority: authority == null ? null : BigInt.from(authority),
  );
}

Future<void> revokePlatformVaultUnlock(
  VaultUnlockAccess access,
  VaultUnlockReceipt result,
) async {
  final session = result.session;
  try {
    await access.revoke({
      'selection': session.selection,
      'host': session.host,
      'handle': session.handle,
      'epoch': session.epoch,
    });
  } catch (_) {
    /* A later source change may already have revoked the view. */
  }
}

Future<void> _abandonRustUnlock({
  required BigInt host,
  required BigInt handle,
  required BigInt epoch,
  BigInt? writer,
  BigInt? authority,
}) async {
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
    } catch (_) {
      /* Native adoption may already have released the writer. */
    }
  }
  // Always revoke the exact token too: a failed Native observer registration
  // can release its writer before Dart receives the failure.
  try {
    await frb.abandonVaultUnlock(
      hostHandle: host,
      sessionHandle: handle,
      epoch: epoch,
    );
  } catch (_) {
    /* Already closed or a newer epoch; neither is touched. */
  }
}


PlatformException recoveryUnlockError(frb.BridgeRecoveryUnlockError error) =>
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
