import 'package:flutter/services.dart';

import '../src/rust/api.dart' as frb;

/// The platform supplies file capabilities; Rust authenticates and owns sessions.
Future<Map<String, dynamic>> unlockSelectedVault({
  required MethodChannel channel,
  required String? selection,
  required String password,
  required bool Function() isCurrent,
}) async {
  PlatformException stale() =>
      PlatformException(code: 'core_4', message: '解锁操作已失效，请重试');
  if (!isCurrent() || selection == null) throw stale();
  Map<String, dynamic>? scope;
  try {
    scope = await channel.invokeMapMethod<String, dynamic>('prepareUnlock', {
      'selection': selection,
    });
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
      (scope['ticket'] as String).length > 256) {
    throw PlatformException(code: 'invalid', message: '无法确认密码库文件，请重新打开');
  }
  frb.BridgeVaultUnlock? unlocked;
  var published = false;
  try {
    unlocked = await frb.unlockVault(
      hostHandle: BigInt.from(scope['host'] as int),
      sourceHandle: BigInt.from(scope['source'] as int),
      password: password,
      requestEditable: scope['requestEditable'] as bool,
    );
    if (!isCurrent()) throw stale();
    if (unlocked.host != BigInt.from(scope['host'] as int) ||
        unlocked.source != BigInt.from(scope['source'] as int) ||
        unlocked.sessionHandle <= BigInt.zero ||
        unlocked.sessionHandle > BigInt.from(0x7fffffffffffffff) ||
        unlocked.epoch <= BigInt.zero ||
        unlocked.epoch > BigInt.from(0x7fffffffffffffff) ||
        (unlocked.editable && scope['requestEditable'] != true)) {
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
    };
  } on frb.BridgeUnlockError catch (error) {
    throw switch (error) {
      frb.BridgeUnlockError.authenticationFailed => PlatformException(
        code: 'core_5',
        message: '主密码不正确，请重试',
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
        });
      } else {
        try {
          await frb.abandonVaultUnlock(
            hostHandle: unlocked.host,
            sessionHandle: unlocked.sessionHandle,
            epoch: unlocked.epoch,
          );
        } catch (_) {
          /* Already revoked; never narrow an oversized handle. */
        }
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
  try {
    await frb.abandonVaultUnlock(
      hostHandle: BigInt.from(result['host'] as int),
      sessionHandle: BigInt.from(result['handle'] as int),
      epoch: BigInt.from(result['epoch'] as int),
    );
  } catch (_) {
    /* Already locked, closed or superseded. */
  }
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
