import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../attachments_dialog.dart';
import '../history_dialog.dart';
import 'vault_workspace_access.dart';

DialogRoute<void> entryAttachmentsRoute(
  BuildContext context, {
  required VaultWorkspaceAccess access,
  required String id,
  required int revision,
  void Function(BuildContext)? onOpen,
  Future<bool> Function(int revision)? add,
  Future<bool> Function(String name, int revision)? remove,
}) => DialogRoute<void>(
  context: context,
  barrierDismissible: false,
  builder: (dialog) {
    onOpen?.call(dialog);
    return AttachmentsDialog(
      initialRevision: revision,
      request: (offset, revision) => access.attachments(id, revision, offset),
      preview: (name, revision) => access.previewAttachment(id, revision, name),
      refreshRevision: () async => (await access.detail(id)).revision.toInt(),
      export: access.canExportAttachment
          ? (name, revision) => access.exportAttachment(id, revision, name)
          : null,
      add: add,
      remove: remove,
    );
  },
);

HistoryDialog entryHistoryDialog({
  required VaultWorkspaceAccess access,
  required String id,
  required int revision,
  required List<TextEditingController> controllers,
  required bool Function() isCurrent,
  Future<HistoryRestoreSaveResult> Function(int, int)? restore,
  Future<HistoryRestoreSaveResult> Function(int, int)? remove,
}) {
  Future<T> read<T>(Future<T> Function() action) async {
    PlatformException stale() => PlatformException(code: 'core_4');
    if (!isCurrent()) throw stale();
    final result = await action();
    if (!isCurrent()) throw stale();
    return result;
  }

  return HistoryDialog(
    controllers: controllers,
    initialRevision: revision,
    page: (offset, revision) => read(() => access.history(id, revision, offset)),
    detail: (index, revision) => read(() => access.historyDetail(id, revision, index)),
    field: (index, revision, name) =>
        read(() => access.historyField(id, revision, index, name)),
    refreshRevision: () => read(() async => (await access.detail(id)).revision.toInt()),
    restore: restore,
    remove: remove,
    copyField: access.canCopy
        ? (index, revision, name, fieldIsCurrent) => access.copyHistoryField(
            id,
            revision,
            index,
            name,
            isSelected: () => isCurrent() && fieldIsCurrent(),
          )
        : null,
  );
}
