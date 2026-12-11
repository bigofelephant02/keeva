import 'dart:async';

import 'package:flutter/foundation.dart' show VoidCallback;

import '../host/effect_host.dart';
import '../src/rust/api/session_views.dart';
import '../src/rust/api/workspace_save.dart';
import '../src/rust/api/workspace_transfer.dart';
import 'draft_save_feedback.dart';

const kTransferGenericErrorText = '操作失败，请稍后重试。';

/// Maps a [TransferErrorView] from import/export parsing or encoding to short Chinese copy.
String transferErrorText(TransferErrorView error) => switch (error) {
  TransferErrorView.unrecognizedFormat => '无法识别此文件格式。',
  TransferErrorView.emptySource => '所选文件没有可导入的内容。',
  TransferErrorView.encryptedJsonUnsupported => '不支持加密的 Bitwarden JSON。',
  TransferErrorView.tooLarge => '所选文件超过大小限制。',
  TransferErrorView.tooManyItems => '条目或分组数量超过上限。',
  TransferErrorView.corrupted => '文件内容已损坏，无法读取。',
  TransferErrorView.notUtf8 => '文件不是有效的 UTF-8 文本。',
  TransferErrorView.wrongPassword => '主密码或密钥文件不正确。',
  TransferErrorView.invalidKeyFile => '密钥文件格式无效，请重新选择。',
  TransferErrorView.unsupportedVersion => '只支持 KDBX 4.0 和 4.1。',
  TransferErrorView.resourceLimit => '打开此文件所需资源超过限制。',
  TransferErrorView.encodeFailed => '未能生成导出文件。',
};

/// Maps a [FileErrorView] from file selection, reading, or writing to short Chinese copy.
String transferFileErrorText(FileErrorView error) => switch (error) {
  FileErrorView.invalidReference => '文件访问已失效，请重新选择。',
  FileErrorView.notFound => '找不到所选文件。',
  FileErrorView.permissionDenied => '没有访问所选文件的权限。',
  FileErrorView.tooLarge => '所选文件超过大小限制。',
  FileErrorView.alreadyExists => '文件已存在，请选择新的文件名。',
  FileErrorView.outcomeUncertain => '无法确认文件是否已写入。请检查所选位置。',
  FileErrorView.unsupported => '此位置不支持安全保存。',
  FileErrorView.io => '读写文件失败。',
  FileErrorView.unexpected => '文件操作失败。',
};

/// Maps a [TransferFailureView] to short Chinese copy.
String transferFailureText(TransferFailureView failure) => switch (failure) {
  TransferFailureView_Transfer(:final field0) => transferErrorText(field0),
  TransferFailureView_File(:final field0) => transferFileErrorText(field0),
};

/// Maps a [TransferApiErrorView] to short Chinese copy.
String transferApiErrorText(TransferApiErrorView error) => switch (error) {
  TransferApiErrorView.stale => '密码库已锁定，请重新解锁。',
  TransferApiErrorView.busy => '正在执行其他操作，请稍候。',
  TransferApiErrorView.readOnly => '当前密码库为只读，无法导入。',
  TransferApiErrorView.saveBlocked => '当前不能保存，请先解决保存冲突。',
  TransferApiErrorView.notReady => '导入尚未就绪，请重新选择文件。',
  TransferApiErrorView.wrongPassword => '主密码不正确。',
  TransferApiErrorView.unsupported => '此位置不支持当前操作。',
};

/// Formats the detected import file format and source hint for display.
String importFormatSourceLabel(ImportPreviewView preview) {
  final formatLabel = switch (preview.format) {
    ImportFormatView.csv => 'CSV',
    ImportFormatView.bitwardenJson => 'Bitwarden JSON',
    ImportFormatView.kdbx => 'KDBX',
  };
  final hintLabel = switch (preview.hint) {
    ImportSourceHintView.generic => '通用',
    ImportSourceHintView.keePassXc => 'KeePassXC',
    ImportSourceHintView.bitwarden => 'Bitwarden',
    ImportSourceHintView.onePassword => '1Password',
    ImportSourceHintView.safari => 'Safari',
    ImportSourceHintView.chrome => 'Chrome',
    ImportSourceHintView.firefox => 'Firefox',
    ImportSourceHintView.kdbx => 'KDBX',
  };
  if (preview.format == ImportFormatView.bitwardenJson &&
      preview.hint == ImportSourceHintView.bitwarden) {
    return formatLabel;
  }
  if (preview.format == ImportFormatView.kdbx &&
      preview.hint == ImportSourceHintView.kdbx) {
    return formatLabel;
  }
  return '$formatLabel · $hintLabel';
}

/// Best-effort cancels an un-committed import state during teardown or session swap.
void bestEffortCancelImport(
  EffectHost host,
  String session,
  ImportPhaseView? phase,
) {
  final hasPending = switch (phase) {
    ImportPhaseView_NeedsCredentials() ||
    ImportPhaseView_Ready() ||
    ImportPhaseView_Choosing() ||
    ImportPhaseView_Reading() => true,
    _ => false,
  };
  if (!hasPending) return;
  try {
    final reply = workspaceImportCancel(session: session);
    unawaited(host.run(reply).catchError((Object _) => const <EventView>[]));
  } on Object {
    // Teardown must stay silent when session is already locked or busy.
  }
}

/// Executes an async transfer action with standardized error handling and active checks.
Future<void> runGuardedTransferOp({
  required bool Function() isActive,
  required Future<void> Function() run,
  required VoidCallback refreshStatus,
  required void Function(TransferApiErrorView error) onApiError,
  required void Function(String message) onUnexpectedError,
  VoidCallback? onFinally,
}) async {
  try {
    await run();
  } on TransferApiErrorView catch (error) {
    if (!isActive()) return;
    refreshStatus();
    onApiError(error);
  } on Object {
    if (!isActive()) return;
    refreshStatus();
    onUnexpectedError(kTransferGenericErrorText);
  } finally {
    if (isActive()) onFinally?.call();
  }
}

/// Commits the parsed import via [EffectHost.runSave] and maps the save outcome.
Future<({bool saved, String? successToast, String? errorToast})>
commitVaultImport({required EffectHost host, required String session}) async {
  final events = await host.runSave(workspaceCommitImport(session: session));
  final result = saveResult(events);
  if (result is SaveEventView_ImportSaved) {
    return (
      saved: true,
      successToast:
          '已导入 ${result.importedEntries} 个条目到「${result.targetGroupName}」',
      errorToast: null,
    );
  }
  final issue = saveIssue(events);
  if (issue == DraftSaveIssueView.readbackUnavailable ||
      issue == DraftSaveIssueView.externalModification ||
      issue == DraftSaveIssueView.outcomeUncertain) {
    await host.notifyChanged();
  }
  return (
    saved: false,
    successToast: null,
    errorToast: draftSaveIssueText(issue),
  );
}

/// Extracts toast feedback from vault export events; returns nulls when cancelled.
({String? successToast, String? errorToast}) resolveExportEvents(
  List<EventView> events,
) {
  for (final event in events) {
    if (event case EventView_VaultExported(:final format)) {
      return (
        successToast: format == ExportFormatView.kdbx
            ? '已导出 KDBX 副本'
            : '已导出明文 CSV',
        errorToast: null,
      );
    }
    if (event case EventView_VaultExportFailed(:final error)) {
      return (successToast: null, errorToast: transferFailureText(error));
    }
  }
  return (successToast: null, errorToast: null);
}
