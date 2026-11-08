import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:keeplune_ui/keeplune_ui.dart';

import '../bridge/totp.dart';
import '../entry_templates.dart';
import '../entry_workspace.dart';
import '../group_labels.dart';
import '../workspace_group_picker.dart';
import '../src/rust/api.dart' show BridgeEntryDetail;
import 'accepted_mutation_save.dart';
import 'draft_history.dart';
import 'draft_save.dart';
import 'draft_submission.dart';
import 'vault_workspace_access.dart';

/// Binds the shared editor to the confirmed writer of a document session.
class DocumentEntryEditor extends ConsumerStatefulWidget {
  const DocumentEntryEditor({
    super.key,
    required this.access,
    required this.detail,
    required this.isSelected,
    required this.onClose,
    required this.groups,
    required this.groupLocationNode,
  });

  final RustVaultWorkspaceAccess access;
  final BridgeEntryDetail detail;
  final bool Function() isSelected;
  final ValueChanged<bool> onClose;
  final List<Map<String, dynamic>> groups;
  final GroupLocationNode? Function(String) groupLocationNode;

  @override
  ConsumerState<DocumentEntryEditor> createState() =>
      _DocumentEntryEditorState();
}

class _DocumentEntryEditorState extends ConsumerState<DocumentEntryEditor> {
  List<EntryDraftField> fields = [];
  DraftHistoryController get history => ref.read(draftHistoryProvider.notifier);
  final receipt = AcceptedMutationSaveCoordinator();
  final removed = <String>{};
  List<Map<String, dynamic>> attachments = [];
  String? get rootGroup =>
      widget.groups
              .where(
                (group) =>
                    group['parent'] == null && group['recycle_bin'] != true,
              )
              .firstOrNull?['id']
          as String?;
  late final String? initialGroup = widget.detail.location?.group == rootGroup
      ? null
      : widget.detail.location?.group;
  late String? group = initialGroup;
  late List<String> tags = List.of(widget.detail.tags);
  bool loading = true, loaded = false, saving = false, blocked = false;
  String? error;
  int attachmentTotal = 0;
  int get revision => widget.detail.revision.toInt();
  bool get current => mounted && widget.access.active && widget.isSelected();
  bool get staged => receipt.pendingRevision != null;

  @override
  void initState() {
    super.initState();
    unawaited(load());
  }

  @override
  void dispose() {
    for (final field in fields) {
      field.dispose();
    }
    super.dispose();
  }

  Future<void> load() async {
    if (!current) return;
    setState(() {
      loading = true;
      error = null;
    });
    try {
      final draft = await widget.access.loadDraft(widget.detail.id, revision, [
        for (final field in widget.detail.fields)
          (name: field.name, protected: field.protected),
      ], isSelected: () => current);
      if (draft == null || !current) return;
      setState(() {
        for (final field in draft.fields) {
          fields.add(EntryDraftField(field.name, field.protected, field.value));
        }
        attachments = [
          for (final item in draft.attachments.attachments)
            {'name': item.name, 'bytes': item.bytes.toInt()},
        ];
        attachmentTotal = draft.attachments.total.toInt();
        loaded = true;
      });
      history.reset(snapshot());
    } on PlatformException catch (failure) {
      if (current) setState(() => error = failure.message ?? '无法读取条目，请重试。');
    } finally {
      if (current) setState(() => loading = false);
    }
  }

  WorkspaceDraft snapshot() => WorkspaceDraft(
    fields: [for (final field in fields) field.snapshot()],
    group: group,
    template: EntryTemplate.login,
    tags: tags,
  );

  void record({bool immediate = false}) {
    if (current && !saving && !staged && !blocked) {
      history.record(snapshot(), immediate: immediate);
    }
  }

  void restore(WorkspaceDraft? draft) {
    if (draft == null) return;
    final retired = fields;
    setState(() {
      fields = [
        for (final field in draft.fields) EntryDraftField.fromSnapshot(field),
      ];
      tags = List.of(draft.tags);
      group = draft.group;
      error = null;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      for (final field in retired) {
        field.dispose();
      }
    });
  }

  DraftSubmission submission() {
    final draft = snapshot();
    return DraftSubmission(
      draft: draft,
      creating: false,
      id: widget.detail.id,
      revision: revision,
      initialGroup: initialGroup,
      initialTags: widget.detail.tags,
      rootGroup: rootGroup,
      attachmentTokens: const [],
      removedAttachments: removed.toList(),
    );
  }

  Future<void> chooseGroup() async {
    final choice = await showDialog<WorkspaceGroupChoice>(
      context: context,
      useRootNavigator: false,
      barrierDismissible: false,
      builder: (_) => workspaceGroupPicker(
        initial: group,
        groups: () => widget.groups,
        isCurrent: () => current,
      ),
    );
    if (choice == null || !current || saving || staged || blocked) return;
    setState(() => group = choice.group);
    record(immediate: true);
  }

  Future<void> save() async {
    if (!current || saving || blocked) return;
    final draft = submission();
    if (!staged && !draft.hasChanges) {
      widget.onClose(false);
      return;
    }
    final validation = staged ? null : draft.validationError;
    if (validation != null) {
      setState(() => error = validation);
      return;
    }
    setState(() {
      saving = true;
      error = null;
    });
    try {
      final result = await const DraftSaveCoordinator().run(
        submission: draft,
        receipt: receipt,
        isCurrent: () => current,
        validateTotp: validateTotpUri,
        accept: (draft) async => (await widget.access.commitDocumentDraft(
          revision,
          draft,
          isSelected: () => current,
        )).revision,
        save: (revision) => widget.access.saveDocument(BigInt.from(revision)),
        onAccepted: (_) {
          if (current) setState(() {});
        },
      );
      if (!current) return;
      if (result == DraftSaveResult.saved) widget.onClose(true);
      if (result == DraftSaveResult.invalidTotp) {
        setState(() => error = '一次性密码 URI 无效，请粘贴标准 otpauth://totp/ 地址');
      }
    } on PlatformException catch (failure) {
      if (current) {
        setState(() {
          blocked =
              !staged &&
              [
                'workspace_unconfirmed',
                'core_14',
                'core_15',
              ].contains(failure.code);
          error = failure.message ?? '无法保存修改，请重试。';
        });
      }
    } finally {
      if (current) setState(() => saving = false);
    }
  }

  Future<void> cancel() async {
    if (saving || staged || blocked) return;
    if (!loaded || !submission().hasChanges) {
      widget.onClose(false);
      return;
    }
    final discard = await showDialog<bool>(
      context: context,
      builder: (context) => KAlertDialog(
        title: const Text('放弃未保存的修改？'),
        actions: [
          KTextAction(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('继续编辑'),
          ),
          KTextAction(
            onPressed: () => Navigator.pop(context, true),
            child: const Text('放弃修改'),
          ),
        ],
      ),
    );
    if (discard == true && current) widget.onClose(false);
  }

  @override
  Widget build(BuildContext context) {
    if (loading) return const Center(child: CircularProgressIndicator());
    if (!loaded) {
      return Center(
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(error ?? '无法读取条目，请重试。'),
            KTextAction(onPressed: load, child: const Text('重试')),
            KTextAction(onPressed: cancel, child: const Text('关闭')),
          ],
        ),
      );
    }
    final historyState = ref.watch(draftHistoryProvider);
    final location = entryGroupLocation(
      group,
      widget.groupLocationNode,
      fallbackName: group == initialGroup ? widget.detail.location?.name : null,
    );
    return EntryWorkspace(
      fields: fields,
      creating: false,
      saving: saving,
      staged: staged,
      submissionBlocked: blocked,
      error: error,
      onSave: save,
      onCancel: staged || blocked ? null : cancel,
      onAddField: (name, protected) {
        setState(
          () => fields.add(EntryDraftField(name, protected, '', isNew: true)),
        );
        record(immediate: true);
      },
      template: EntryTemplate.login,
      onTemplateSelected: (_) async {},
      generatePassword: (options) => widget.access.generate(revision, options),
      groupName: location.label ?? '密码库根目录',
      locationSegments: location.segments,
      onChooseGroup: rootGroup == null ? null : chooseGroup,
      canUndo: historyState.canUndo,
      canRedo: historyState.canRedo,
      onUndo: () => restore(history.undo(snapshot())),
      onRedo: () => restore(history.redo()),
      onDraftChanged: record,
      onAddTotp: () {
        setState(() {
          final existing = fields
              .where((field) => field.name == 'otp')
              .firstOrNull;
          if (existing == null) {
            fields.add(EntryDraftField('otp', true, '', isNew: true));
          } else {
            existing.removed = false;
          }
        });
        record(immediate: true);
      },
      onMoveField: (index, delta) {
        final next = index + delta;
        if (next < 0 || next >= fields.length) return;
        setState(() => fields.insert(next, fields.removeAt(index)));
        record(immediate: true);
      },
      attachments: attachments,
      attachmentTotal: attachmentTotal,
      addedAttachments: const [],
      onAddAttachment: null,
      onRemoveAddedAttachment: (_) {},
      removedAttachments: removed,
      onToggleAttachmentRemoval: (name) => setState(() {
        if (!removed.add(name)) removed.remove(name);
      }),
      tags: tags,
      onTagsChanged: (value) {
        setState(() => tags = value);
        record(immediate: true);
      },
    );
  }
}
