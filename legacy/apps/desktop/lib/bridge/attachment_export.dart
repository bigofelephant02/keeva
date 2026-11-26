import 'package:flutter/services.dart';

import '../platform/attachment_export_access.dart';
import '../src/rust/api.dart' as frb;
import 'editing_state.dart';

PlatformException _stale() =>
    PlatformException(code: 'core_4', message: '操作已失效，请重新打开附件列表');
PlatformException _uncertain() =>
    PlatformException(code: 'core_15', message: '附件可能已导出，请检查所选位置后再决定是否重试');

Future<bool> exportEntryAttachment({
  required BridgeUnlockState session,
  required AttachmentExportAccess access,
  required String entryId,
  required String attachmentName,
  required BigInt expectedRevision,
  required bool Function() isCurrent,
}) async {
  AttachmentExportScope? scope;
  Object? failure;
  try {
    final result = await frb.runAttachmentExport(
      host: BigInt.from(session.host),
      session: BigInt.from(session.handle),
      epoch: BigInt.from(session.epoch),
      entryId: entryId,
      attachmentName: attachmentName,
      revision: expectedRevision,
      open: () async {
        if (!isCurrent())
          return const frb.BridgeAttachmentExportOpenReply(failed: false);
        try {
          scope = await access.open(session, attachmentName);
          final value = scope;
          return frb.BridgeAttachmentExportOpenReply(
            failed: false,
            scope: value == null
                ? null
                : frb.BridgeAttachmentExportScope(
                    host: BigInt.from(value.host),
                    session: BigInt.from(value.handle),
                    epoch: BigInt.from(value.epoch),
                    registration: BigInt.from(value.registration),
                  ),
          );
        } catch (error) {
          failure = error;
          return const frb.BridgeAttachmentExportOpenReply(failed: true);
        }
      },
      close: () async {
        try {
          await scope?.release();
          return true;
        } catch (_) {
          // Rust decides whether a failed release leaves the export unconfirmed.
          return false;
        }
      },
      isCurrent: isCurrent,
    );
    return result;
  } on frb.BridgeAttachmentExportError catch (error) {
    if (error == frb.BridgeAttachmentExportError.storageUnavailable &&
        failure != null) {
      throw failure!;
    }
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
    rethrow;
  } catch (_) {
    throw _uncertain();
  }
}
