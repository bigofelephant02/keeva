import 'package:flutter/services.dart';

import '../platform/attachment_export_access.dart';
import '../src/rust/api.dart' as frb;
import 'editing_state.dart';

const _maxInteger = 0x7fffffffffffffff;
PlatformException _stale() =>
    PlatformException(code: 'core_4', message: '操作已失效，请重新打开附件列表');
PlatformException _uncertain() =>
    PlatformException(code: 'core_15', message: '附件可能已导出，请检查所选位置后再决定是否重试');

/// Export directly from Rust to a create-only authorized destination. Neither
/// attachment bytes nor output paths pass through Flutter or the platform bridge.
Future<bool> exportEntryAttachment({
  required BridgeUnlockState session,
  required AttachmentExportAccess access,
  required String entryId,
  required String attachmentName,
  required BigInt expectedRevision,
  required bool Function() isCurrent,
}) async {
  if (!isCurrent()) throw _stale();
  if (expectedRevision < BigInt.zero ||
      expectedRevision > BigInt.from(_maxInteger)) {
    throw PlatformException(code: 'core_1', message: '附件版本无效，请重新打开附件列表');
  }
  final scope = await access.open(session, attachmentName);
  if (scope == null) {
    if (!isCurrent()) throw _stale();
    return false;
  }
  final registration = scope.registration;
  if (registration <= 0 || registration > _maxInteger) {
    throw PlatformException(code: 'core_1', message: '无法确认导出文件授权，请重新选择位置');
  }
  var missingExport = false;
  try {
    if (!isCurrent() ||
        scope.host != session.host ||
        scope.handle != session.handle ||
        scope.epoch != session.epoch) {
      throw _stale();
    }
    try {
      final result = await frb.exportEntryAttachment(
        hostHandle: BigInt.from(session.host),
        sessionHandle: BigInt.from(session.handle),
        epoch: BigInt.from(session.epoch),
        registration: BigInt.from(registration),
        entryId: entryId,
        attachmentName: attachmentName,
        expectedRevision: expectedRevision,
      );
      if (!isCurrent() ||
          result.host != BigInt.from(session.host) ||
          result.sessionHandle != BigInt.from(session.handle) ||
          result.epoch != BigInt.from(session.epoch) ||
          result.registration != BigInt.from(registration) ||
          result.revision != expectedRevision)
        throw _uncertain();
      return true;
    } on frb.BridgeAttachmentExportError catch (error) {
      throw switch (error) {
        frb.BridgeAttachmentExportError.conflict => PlatformException(
          code: 'core_10',
          message: '目标文件已存在，或条目已改变。请使用新文件名；条目改变时刷新附件列表。',
        ),
        frb.BridgeAttachmentExportError.invalidArgument => PlatformException(
          code: 'core_1',
          message: '无法使用此文件名，请缩短名称并避免路径字符。',
        ),
        frb.BridgeAttachmentExportError.invalidHandle ||
        frb.BridgeAttachmentExportError.locked ||
        frb.BridgeAttachmentExportError.staleEpoch => _stale(),
        frb.BridgeAttachmentExportError.notFound => PlatformException(
          code: 'core_11',
          message: '附件已不存在，请重新打开附件列表',
        ),
        frb.BridgeAttachmentExportError.resourceLimit => PlatformException(
          code: 'core_9',
          message: '附件超出当前安全处理范围',
        ),
        frb.BridgeAttachmentExportError.storageUnavailable => PlatformException(
          code: 'core_13',
          message: '无法保存附件，请检查磁盘空间和文件夹权限',
        ),
        _ => _uncertain(),
      };
    } on UnimplementedError {
      missingExport = true;
      rethrow;
    } catch (_) {
      throw _uncertain();
    }
  } finally {
    try {
      await access.close(session.host, registration);
    } on Exception {
      // The output may already exist. A cleanup failure cannot authorize a retry.
      if (!missingExport) throw _uncertain();
    }
  }
}
