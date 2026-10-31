import 'package:flutter/services.dart';

import '../src/rust/api.dart' as frb;

/// The platform supplies file capabilities; Rust authenticates and owns sessions.
Future<Map<String, dynamic>> unlockSelectedVault({
  required MethodChannel channel,
  required String? selection,
  required String password,
  required bool Function() isCurrent,
  bool restore = false,
}) async {
  PlatformException stale() =>
      PlatformException(code: 'core_4', message: '解锁操作已失效，请重试');
  if (!isCurrent() || selection == null) throw stale();
  Map<String, dynamic>? scope;
  try {
    scope = await channel.invokeMapMethod<String, dynamic>(
      restore ? 'prepareRestoreUnlock' : 'prepareUnlock',
      {'selection': selection},
    );
  } on PlatformException {
    rethrow;
  } catch (_) {
    throw PlatformException(code: 'unlock', message: '无法准备解锁，请重新打开密码库');
  }
  if (!isCurrent()) throw stale();
  if (scope == null ||
      scope['host'] is! int ||
      (scope['host'] as int) <= 0 ||
      scope['source'] is! int ||
      (scope['source'] as int) <= 0 ||
      scope['selection'] != selection ||
      scope['requestEditable'] is! bool ||
      scope['ticket'] is! String ||
      (scope['ticket'] as String).isEmpty ||
      (scope['ticket'] as String).length > 256 ||
      (restore &&
          (scope['registration'] is! int ||
              (scope['registration'] as int) <= 0))) {
    throw PlatformException(code: 'invalid', message: '无法确认密码库文件，请重新打开');
  }
  frb.BridgeVaultUnlock? unlocked;
  frb.BridgeRecoveryUnlock? restored;
  var published = false;
  try {
    if (restore) {
      restored = await frb.restoreVault(
        hostHandle: BigInt.from(scope['host'] as int),
        sourceHandle: BigInt.from(scope['source'] as int),
        registration: BigInt.from(scope['registration'] as int),
        password: password,
      );
      unlocked = frb.BridgeVaultUnlock(
        host: restored.host,
        source: restored.source,
        sessionHandle: restored.sessionHandle,
        epoch: restored.epoch,
        editable: true,
        vaultName: restored.vaultName,
      );
    } else {
      unlocked = await frb.unlockVault(
        hostHandle: BigInt.from(scope['host'] as int),
        sourceHandle: BigInt.from(scope['source'] as int),
        password: password,
        requestEditable: scope['requestEditable'] as bool,
      );
    }
    if (!isCurrent()) throw stale();
    if (unlocked.host != BigInt.from(scope['host'] as int) ||
        unlocked.source != BigInt.from(scope['source'] as int) ||
        unlocked.sessionHandle <= BigInt.zero ||
        unlocked.sessionHandle > BigInt.from(0x7fffffffffffffff) ||
        unlocked.epoch <= BigInt.zero ||
        unlocked.epoch > BigInt.from(0x7fffffffffffffff) ||
        (unlocked.editable && scope['requestEditable'] != true) ||
        (restored != null &&
            (restored.registration !=
                    BigInt.from(scope['registration'] as int) ||
                restored.writer <= BigInt.zero ||
                restored.writer > BigInt.from(0x7fffffffffffffff) ||
                restored.authority <= BigInt.zero ||
                restored.authority > BigInt.from(0x7fffffffffffffff)))) {
      throw PlatformException(code: 'invalid', message: '解锁结果无效，请重试');
    }
    final accepted = await channel.invokeMethod<bool>('activateUnlocked', {
      'selection': selection,
      'ticket': scope['ticket'],
      'host': unlocked.host.toInt(),
      'source': unlocked.source.toInt(),
      'handle': unlocked.sessionHandle.toInt(),
      'epoch': unlocked.epoch.toInt(),
      'editable': unlocked.editable,
      'vaultName': unlocked.vaultName,
      if (restored != null) ...{
        'registration': restored.registration.toInt(),
        'writer': restored.writer.toInt(),
        'authority': restored.authority.toInt(),
      },
    });
    if (!isCurrent()) throw stale();
    if (accepted != true) throw stale();
    published = true;
    return {
      'host': unlocked.host.toInt(),
      'handle': unlocked.sessionHandle.toInt(),
      'epoch': unlocked.epoch.toInt(),
      'editable': unlocked.editable,
      'selection': selection,
      'vaultName': unlocked.vaultName,
      if (restored != null) 'writer': restored.writer.toInt(),
    };
  } on frb.BridgeRecoveryUnlockError catch (error) {
    throw switch (error) {
      frb.BridgeRecoveryUnlockError.authenticationFailed => PlatformException(
        code: 'core_5',
        message: '无法验证恢复记录，请使用最后一次设置的主密码',
      ),
      frb.BridgeRecoveryUnlockError.resourceLimit => PlatformException(
        code: 'core_9',
        message: '恢复记录超出当前安全处理范围',
      ),
      frb.BridgeRecoveryUnlockError.storageUnavailable => PlatformException(
        code: 'core_13',
        message: '无法读取恢复记录，请检查磁盘空间和文件授权后重试',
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
      _ => stale(),
    };
  } on frb.BridgeUnlockError catch (error) {
    throw switch (error) {
      frb.BridgeUnlockError.authenticationFailed => PlatformException(
        code: 'core_5',
        message: '无法验证主密码。请检查密码；当前版本暂不支持需要密钥文件的密码库。',
      ),
      frb.BridgeUnlockError.unsupportedFormat => PlatformException(
        code: 'core_7',
        message: '当前版本暂不支持此密码库，请使用其他客户端检查格式',
      ),
      frb.BridgeUnlockError.resourceLimit => PlatformException(
        code: 'core_9',
        message: '密码库超出当前安全处理范围，请使用其他客户端检查配置',
      ),
      frb.BridgeUnlockError.invalidDatabase => PlatformException(
        code: 'core_6',
        message: '无法读取密码库，请检查文件是否完整',
      ),
      frb.BridgeUnlockError.invalidKeyFile => PlatformException(
        code: 'core_12',
        message: '此密码库可能需要当前版本不支持的解锁凭据',
      ),
      frb.BridgeUnlockError.locked ||
      frb.BridgeUnlockError.staleEpoch ||
      frb.BridgeUnlockError.invalidHandle ||
      frb.BridgeUnlockError.conflict ||
      frb.BridgeUnlockError.notFound => stale(),
      _ => PlatformException(code: 'unlock', message: '无法解锁密码库，请重试'),
    };
  } on PlatformException {
    rethrow;
  } catch (_) {
    throw PlatformException(code: 'unlock', message: '无法解锁密码库，请重试');
  } finally {
    if (!published &&
        unlocked != null &&
        unlocked.host == BigInt.from(scope['host'] as int) &&
        unlocked.source == BigInt.from(scope['source'] as int) &&
        unlocked.sessionHandle > BigInt.zero &&
        unlocked.epoch > BigInt.zero) {
      if (unlocked.sessionHandle <= BigInt.from(0x7fffffffffffffff) &&
          unlocked.epoch <= BigInt.from(0x7fffffffffffffff)) {
        await revokeVaultUnlockResult(channel, {
          'selection': selection,
          'host': unlocked.host.toInt(),
          'handle': unlocked.sessionHandle.toInt(),
          'epoch': unlocked.epoch.toInt(),
          if (restored != null &&
              restored.writer > BigInt.zero &&
              restored.writer <= BigInt.from(0x7fffffffffffffff))
            'writer': restored.writer.toInt(),
        });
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
  MethodChannel channel,
  Map<String, dynamic> result,
) async {
  if (result['host'] is! int ||
      result['handle'] is! int ||
      result['epoch'] is! int)
    return;
  await _abandonRustUnlock(
    host: BigInt.from(result['host'] as int),
    handle: BigInt.from(result['handle'] as int),
    epoch: BigInt.from(result['epoch'] as int),
    writer: result['writer'] is int && (result['writer'] as int) > 0
        ? BigInt.from(result['writer'] as int)
        : null,
  );
  try {
    await channel.invokeMethod<bool>('revokeUnlocked', {
      'selection': result['selection'],
      'host': result['host'],
      'handle': result['handle'],
      'epoch': result['epoch'],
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
}) async {
  if (writer != null) {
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
