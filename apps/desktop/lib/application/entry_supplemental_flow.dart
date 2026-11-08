import 'package:flutter/material.dart';

import '../attachments_dialog.dart';
import '../history_dialog.dart';
import 'vault_workspace_access.dart';

DialogRoute<void> entryAttachmentsRoute(
  BuildContext context, {
  required VaultWorkspaceAccess access,
  required String id,
  required int revision,
  void Function(BuildContext)? onOpen,
  Future<bool> Function(String, Map<String, dynamic>)? action,
}) => DialogRoute<void>(
  context: context,
  barrierDismissible: false,
  builder: (dialog) {
    onOpen?.call(dialog);
    return entryAttachmentsDialog(
      access: access, id: id, revision: revision, action: action,
    );
  },
);

AttachmentsDialog entryAttachmentsDialog({
  required VaultWorkspaceAccess access,
  required String id,
  required int revision,
  Future<bool> Function(String, Map<String, dynamic>)? action,
  bool allowAdd = true,
  bool Function()? isSavePending,
}) => AttachmentsDialog(
  editable: action != null,
  initialRevision: revision,
  request: (offset, revision) => access.attachments(id, revision, offset),
  preview: (name, revision) => access.previewAttachment(id, revision, name),
  refreshRevision: () async => (await access.detail(id)).revision.toInt(),
  export: access.canExportAttachment
      ? (name, revision) => access.exportAttachment(id, revision, name)
      : null,
  action: action,
  allowAdd: allowAdd,
  isSavePending: isSavePending,
);

HistoryDialog entryHistoryDialog({
  required VaultWorkspaceAccess access,
  required String id,
  required int revision,
  required List<TextEditingController> controllers,
  bool allowCloseWhileStaged = true,
  Future<HistoryRestoreSaveResult> Function(int, int)? restore,
  Future<HistoryRestoreSaveResult> Function(int, int)? remove,
}) => HistoryDialog(
  controllers: controllers,
  initialRevision: revision,
  page: (offset, revision) => access.history(id, revision, offset),
  detail: (index, revision) => access.historyDetail(id, revision, index),
  field: (index, revision, name) =>
      access.historyField(id, revision, index, name),
  refreshRevision: () async => (await access.detail(id)).revision.toInt(),
  restore:
      restore ??
      (_, _) async =>
          const HistoryRestoreSaveResult(saved: false, staged: false),
  remove: remove,
  editable: restore != null,
  allowCloseWhileStaged: allowCloseWhileStaged,
  copyField: access.canCopy
      ? (index, revision, name, isCurrent) => access.copyHistoryField(
          id,
          revision,
          index,
          name,
          isSelected: isCurrent,
        )
      : null,
);
