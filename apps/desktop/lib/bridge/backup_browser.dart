import 'package:flutter/services.dart';

import '../src/rust/api.dart' as frb;
import 'editing_state.dart';

class BackupReadScope {
  const BackupReadScope(this.request);
  final frb.BridgeBackupReadRequest request;

  static BackupReadScope? parse(Object? raw, BridgeUnlockState? session) {
    if (raw == null) return null;
    if (raw is! Map ||
        ![
          'host',
          'source',
          'sourceEpoch',
          'registration',
        ].every((key) => raw[key] is int && (raw[key] as int) > 0) ||
        (session != null && raw['host'] != session.host)) {
      throw PlatformException(code: 'backup', message: '备份位置已改变，请重新浏览备份');
    }
    return BackupReadScope(
      frb.BridgeBackupReadRequest(
        hostHandle: BigInt.from(raw['host'] as int),
        sourceHandle: BigInt.from(raw['source'] as int),
        sourceEpoch: BigInt.from(raw['sourceEpoch'] as int),
        registration: BigInt.from(raw['registration'] as int),
        sessionHandle: session == null
            ? null
            : BigInt.from(session.handle),
        epoch: session == null ? null : BigInt.from(session.epoch),
      ),
    );
  }

  Future<frb.BridgeBackupList> page(int offset) async {
    try {
      final page = await frb.queryBackupList(
        request: request,
        offset: BigInt.from(offset),
        limit: 10,
      );
      if (page.registration != request.registration ||
          page.sourceEpoch != request.sourceEpoch ||
          page.offset != BigInt.from(offset) ||
          page.items.length > 10 ||
          page.total < page.offset + BigInt.from(page.items.length) ||
          (page.items.isEmpty && page.offset < page.total) ||
          page.items.any(
            (item) =>
                item.entryToken <= BigInt.zero ||
                item.bytes < BigInt.zero ||
                item.bytes > BigInt.from(32 * 1024 * 1024) ||
                item.unixSeconds < BigInt.zero ||
                item.unixSeconds > BigInt.from(8640000000000),
          )) {
        throw StateError('Invalid backup projection');
      }
      return page;
    } catch (e) {
      throw backupReadFailure(e);
    }
  }

  Future<frb.BridgeBackupVerification> verify(
    frb.BridgeBackupItem item,
    String password,
  ) async {
    try {
      final result = await frb.verifyBackup(
        request: request,
        entryToken: item.entryToken,
        password: password,
      );
      if (result.registration != request.registration ||
          result.sourceEpoch != request.sourceEpoch ||
          result.verifiedToken <= BigInt.zero ||
          result.total < BigInt.zero) {
        throw StateError('Invalid backup verification');
      }
      return result;
    } catch (e) {
      throw backupReadFailure(e);
    }
  }
}

PlatformException backupReadFailure(Object error) {
  if (error is PlatformException) return error;
  if (error is frb.BridgeBackupReadError) {
    return PlatformException(
      code: 'backup_${error.name}',
      message: switch (error) {
        frb.BridgeBackupReadError.authenticationFailed =>
          '主密码不正确，请输入该备份保存时使用的主密码',
        frb.BridgeBackupReadError.storageUnavailable =>
          '无法访问备份位置，请检查磁盘与文件夹权限后重试',
        frb.BridgeBackupReadError.corruptBackup ||
        frb.BridgeBackupReadError.invalidDatabase => '备份文件已损坏，无法校验',
        frb.BridgeBackupReadError.unsupportedFormat ||
        frb.BridgeBackupReadError.invalidKeyFile =>
          '当前版本无法使用该备份，请使用兼容的 KeePass 客户端打开',
        frb.BridgeBackupReadError.resourceLimit =>
          '备份超过当前可处理范围，请使用兼容的 KeePass 客户端打开',
        frb.BridgeBackupReadError.conflict ||
        frb.BridgeBackupReadError.notFound ||
        frb.BridgeBackupReadError.staleEpoch ||
        frb.BridgeBackupReadError.invalidHandle ||
        frb.BridgeBackupReadError.locked => '密码库、备份文件或备份位置已改变，请重新浏览备份',
        _ => '无法读取备份，请关闭后重新浏览',
      },
    );
  }
  return PlatformException(code: 'backup', message: '无法读取备份，请关闭后重新浏览');
}
