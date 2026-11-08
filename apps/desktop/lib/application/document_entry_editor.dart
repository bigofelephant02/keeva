import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:keeplune_ui/keeplune_ui.dart';

import '../bridge/totp.dart';
import '../entry_templates.dart';
import '../entry_workspace.dart';
import '../group_labels.dart';
import '../platform/safe_write_access.dart';
import '../platform/attachment_staging_access.dart';
import '../platform/composition.dart';
import '../totp_setup_dialog.dart';
import 'draft_attachments.dart';
import '../workspace_group_picker.dart';
import '../src/rust/api.dart' show BridgeEntryDetail;
import 'accepted_mutation_save.dart';
import 'action_registry.dart';
import 'entry_shortcuts.dart';
import 'draft_history.dart';
import 'draft_form.dart';
import 'draft_lifecycle.dart';
import 'draft_dialogs.dart';
import 'draft_save.dart';
import 'draft_submission.dart';
import 'vault_workspace_access.dart';

/// Binds the shared editor to the confirmed writer of a document session.
class DocumentEntryEditor extends ConsumerStatefulWidget {
  const DocumentEntryEditor({
    super.key,
    required this.access,
    this.detail,
    this.leading,
    this.initialGroupId,
    this.onCreated,
    required this.isSelected,
    required this.onClose,
    required this.groups,
    this.readGroups,
    this.hasMoreGroups,
    this.loadMoreGroups,
    required this.groupLocationNode,
  });

  final RustVaultWorkspaceAccess access;
  final BridgeEntryDetail? detail;
  final Widget? leading;
  final String? initialGroupId;
  final ValueChanged<String>? onCreated;
  final bool Function() isSelected;
  final ValueChanged<bool> onClose;
  final List<Map<String, dynamic>> groups;
  final List<Map<String, dynamic>> Function()? readGroups;
  final bool Function()? hasMoreGroups;
  final Future<void> Function()? loadMoreGroups;
  final GroupLocationNode? Function(String) groupLocationNode;

  @override
  ConsumerState<DocumentEntryEditor> createState() =>
      _DocumentEntryEditorState();
}

class _DocumentEntryEditorState extends ConsumerState<DocumentEntryEditor> {
  List<EntryDraftField> fields = [];
  DraftHistoryController get history => ref.read(draftHistoryProvider.notifier);
  final receipt = AcceptedMutationSaveCoordinator();
  DraftAttachments draftAttachments = DraftAttachments();
  Set<String> get removed => draftAttachments.removed;
  List<DraftAttachment> get added => draftAttachments.added;
  List<DraftAttachment> get attachments => draftAttachments.existing;
  late final SafeWriteAccess? draftWriteAccess = widget
      .access
      .writeAccess
      ?.call();
  AttachmentStagingAccess? attachmentStaging;
  bool selectingAttachment = false, generating = false;
  final draftDialogs = DraftDialogs();

  bool loadingMoreAttachments = false;
  String? get rootGroup =>
      widget.groups
              .where(
                (group) =>
                    group['parent'] == null && group['recycle_bin'] != true,
              )
              .firstOrNull?['id']
          as String?;
  String? get originalGroup =>
      widget.detail?.location?.group ?? widget.initialGroupId;
  late DraftForm form = DraftForm(
    group: originalGroup == rootGroup ? null : originalGroup,
    initialGroup: originalGroup == rootGroup ? null : originalGroup,
    tags: widget.detail?.tags ?? const [],
    initialTags: widget.detail?.tags ?? const [],
  );

  String? get initialGroup => form.initialGroup;
  List<String> get initialTags => form.initialTags;
  String? get group => form.group;
  List<String> get tags => form.tags;
  String? get error => form.error;
  set error(String? value) => form = form.copyWith(error: () => value);
  late WorkspaceDraft initialDraft;
  late DraftLifecycle lifecycle = DraftLifecycle(
    phase: DraftPhase.loading,
    creating: creating,
  );
  bool loading = true, loaded = false, blocked = false;
  bool get saving => lifecycle.saving;
  String? createdId;
  int attachmentTotal = 0;
  late int revision;
  bool get creating => widget.detail == null;
  bool get current => mounted && widget.access.active && widget.isSelected();
  bool get staged => lifecycle.staged;

  @override
  void initState() {
    super.initState();
    unawaited(load());
  }

  @override
  void dispose() {
    closeAttachmentScope();
    final staging = attachmentStaging;
    if (draftWriteAccess is! DocumentSafeWriteAccess && staging != null) {
      for (final attachment in added) {
        final token = attachment.token;
        if (token != null) {
          unawaited(staging.discard(token).catchError((Object _) {}));
        }
      }
    }
    draftDialogs.close(afterFrame: true);
    for (final field in fields) {
      field.dispose();
    }
    super.dispose();
  }

  Future<void> load() async {
    if (!current || !lifecycle.loading) return;
    setState(() {
      loading = true;
      error = null;
    });
    try {
      final detail = widget.detail;
      if (detail == null) {
        final observed = await widget.access.documentCleanRevision();
        if (!current || !lifecycle.loading) return;
        setState(() {
          revision = observed.toInt();
          fields = newEntryDraftFields(EntryTemplate.login);
          lifecycle = lifecycle.loaded()!;
          loaded = true;
        });
        initialDraft = snapshot();
        history.reset(initialDraft);
        return;
      }
      revision = detail.revision.toInt();
      final draft = await widget.access.loadDraft(detail.id, revision, [
        for (final field in detail.fields)
          (name: field.name, protected: field.protected),
      ], isSelected: () => current);
      if (draft == null || !current || !lifecycle.loading) return;
      setState(() {
        for (final field in draft.fields) {
          fields.add(EntryDraftField(field.name, field.protected, field.value));
        }
        draftAttachments = draftAttachments.withExisting([
          for (final item in draft.attachments.attachments)
            DraftAttachment(name: item.name, bytes: item.bytes.toInt()),
        ]);
        attachmentTotal = draft.attachments.total.toInt();
        lifecycle = lifecycle.loaded()!;
        loaded = true;
      });
      initialDraft = snapshot();
      history.reset(initialDraft);
    } on PlatformException catch (failure) {
      if (current) setState(() => error = failure.message ?? '无法读取条目，请重试。');
    } finally {
      if (current) setState(() => loading = false);
    }
  }

  Future<void> loadMoreAttachments() async {
    final detail = widget.detail;
    if (!current || detail == null || loadingMoreAttachments ||
        saving || staged || blocked) return;
    bool valid() => current && identical(detail, widget.detail) &&
        !saving && !staged && !blocked;
    setState(() => loadingMoreAttachments = true);
    try {
      final items = await readMoreDraftAttachments(
        existing: attachments,
        revision: revision,
        total: attachmentTotal,
        read: (offset) => widget.access.attachments(detail.id, revision, offset),
        isCurrent: valid,
      );
      if (items != null && valid()) {
        setState(() => draftAttachments = draftAttachments.withExisting(items));
      }
    } on PlatformException catch (failure) {
      if (valid()) setState(() => error = failure.message ?? '无法读取更多附件，请重试');
    } finally {
      if (current) setState(() => loadingMoreAttachments = false);
    }
  }

  WorkspaceDraft snapshot() =>
      form.copyWith(fields: [for (final field in fields) field.snapshot()]).snapshot;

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
      form = form.copyWith(
        tags: draft.tags,
        group: () => draft.group,
        template: draft.template,
        error: () => null,
      );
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
      creating: creating,
      id: widget.detail?.id,
      revision: revision,
      initialGroup: initialGroup,
      initialTags: initialTags,
      rootGroup: rootGroup,
      attachmentTokens: [
        for (final attachment in added)
          if (attachment.token case final token?) token,
      ],
      removedAttachments: removed.toList(),
    );
  }

  Future<void> addTotp() async {
    bool canAdd() => current &&
        !saving &&
        !staged &&
        !blocked &&
        !fields.any((field) => field.name == 'otp' && !field.removed);
    if (!canAdd()) return;
    final images = ref.read(platformServicesProvider).totpQrImages;
    final uri = await draftDialogs.show<String>(
      context,
      (_) => TotpSetupDialog.forEditor(images),
      barrierDismissible: true,
    );
    if (uri == null || !canAdd()) return;
    setState(() => installDraftTotp(fields, uri));
    record(immediate: true);
  }

  Future<void> chooseGroup() async {
    final choice = await draftDialogs.show<WorkspaceGroupChoice>(
      context,
      (_) => workspaceGroupPicker(
        initial: group,
        groups: widget.readGroups ?? () => widget.groups,
        hasMore: widget.hasMoreGroups,
        loadMore: widget.loadMoreGroups,
        isCurrent: () => current,
      ),
    );
    if (choice == null || !current || saving || staged || blocked) return;
    setState(() => form = form.copyWith(group: () => choice.group));
    record(immediate: true);
  }

  void closeAttachmentScope() {
    final access = draftWriteAccess;
    if (access is DocumentSafeWriteAccess) {
      unawaited(access.close(widget.access.session).catchError((Object _) {}));
    }
  }

  Future<void> changeAttachment({String? removeToken}) async {
    final access = draftWriteAccess;
    if (!current ||
        saving ||
        staged ||
        blocked ||
        selectingAttachment ||
        access is! AttachmentWriteAccess)
      return;
    setState(() => selectingAttachment = true);
    try {
      final session = widget.access.session;
      final staging = await access.attachmentStaging(session);
      if (!current) return;
      if (staging == null)
        throw PlatformException(code: 'attachment_unavailable');
      attachmentStaging = staging;
      if (removeToken != null) {
        await staging.discard(removeToken);
        if (current)
          setState(
            () => draftAttachments = draftAttachments.withoutAdded(removeToken),
          );
      } else {
        bool ownsToken(String token) =>
            added.any((item) => item.token == token);
        final attachment = await stageDraftAttachment(
          access: staging,
          session: session,
          isCurrent: () => current,
          alreadyOwned: ownsToken,
        );
        if (attachment != null && current && !ownsToken(attachment.token!)) {
          setState(() => draftAttachments = draftAttachments.withAdded(attachment));
        }
      }
    } catch (_) {
      if (current) setState(() => error = '无法处理附件，请重试。');
    } finally {
      if (current) setState(() => selectingAttachment = false);
    }
  }

  bool get canSave => current && loaded && !saving &&
      !selectingAttachment && !generating && !blocked && !confirmingDiscard;

  late final draftCommands = ActionRegistry({
    AppCommand.save: CommandBinding(enabled: () => canSave, execute: save),
  });

  Future<void> save() async {
    if (!canSave) return;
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
    final savingState = lifecycle.beginSave();
    if (savingState == null) return;
    setState(() {
      lifecycle = savingState;
      error = null;
    });
    try {
      final result = await const DraftSaveCoordinator().run(
        submission: draft,
        receipt: receipt,
        isCurrent: () => current,
        validateTotp: validateTotpUri,
        accept: (draft) async {
          final accepted = await widget.access.commitDocumentDraft(
            revision,
            draft,
            isSelected: () => current,
            attachmentAccess: draft.attachmentTokens.isEmpty
                ? null
                : draftWriteAccess as AttachmentWriteAccess,
          );
          if (creating) createdId = accepted.entryId;
          return accepted.revision;
        },
        save: (revision) => widget.access.saveDocument(BigInt.from(revision)),
        onAccepted: (_) {
          closeAttachmentScope();
          if (current) {
            setState(() {
              lifecycle = lifecycle.markStaged()!;
              draftAttachments = draftAttachments.accepted();
            });
          }
        },
      );
      if (!current) return;
      if (result == DraftSaveResult.saved) {
        final id = createdId;
        if (id != null && widget.onCreated != null) {
          widget.onCreated!(id);
        } else {
          widget.onClose(true);
        }
      }
      if (result == DraftSaveResult.invalidTotp) {
        setState(() => error = '一次性密码 URI 无效，请粘贴标准 otpauth://totp/ 地址');
      }
    } on PlatformException catch (failure) {
      if (current) {
        final kind = classifyDraftSaveFailure(failure, accepted: staged);
        setState(() {
          blocked = kind == DraftSaveFailureKind.submissionUnconfirmed ||
              kind == DraftSaveFailureKind.sourceConflict ||
              kind == DraftSaveFailureKind.recoveryRequired;
          error = draftSaveFailureMessage(kind, failure);
        });
      }
    } finally {
      if (current) setState(() => lifecycle = lifecycle.endSave() ?? lifecycle);
    }
  }

  bool confirmingDiscard = false;

  Future<void> cancel() async {
    if (!current ||
        saving ||
        selectingAttachment ||
        staged ||
        blocked ||
        confirmingDiscard) {
      return;
    }
    if (!loaded ||
        (snapshot().sameAs(initialDraft) && added.isEmpty && removed.isEmpty)) {
      widget.onClose(false);
      return;
    }
    confirmingDiscard = true;
    try {
      final discard = await draftDialogs.show<bool>(
        context,
        discardEntryDraftDialog,
      );
      if (discard == true && current) widget.onClose(false);
    } finally {
      confirmingDiscard = false;
    }
  }

  @override
  Widget build(BuildContext context) => VaultBackAction(
    onBack: () => unawaited(cancel()),
    child: VaultPageShortcuts(
      commands: draftCommands,
      useMeta: ref.watch(platformServicesProvider).useMetaForShortcuts,
      child: editor(context),
    ),
  );

  Widget editor(BuildContext context) {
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
      fallbackName: group == initialGroup
          ? widget.detail?.location?.name
          : null,
    );
    return EntryWorkspace(
      fields: fields,
      leading: widget.leading,
      onPresentationChanged: (name, value) {
        history.flush(snapshot());
        setState(() => fields = updateEntryDraftPresentation(fields, name, value));
        record(immediate: true);
      },
      creating: creating,
      saving: saving || selectingAttachment,
      staged: staged,
      submissionBlocked: blocked,
      error: error,
      onSave: () => unawaited(draftCommands.invoke(AppCommand.save)),
      onCancel: staged || blocked ? null : cancel,
      onAddField: (name, protected) {
        setState(
          () => fields.add(EntryDraftField(name, protected, '', isNew: true)),
        );
        record(immediate: true);
      },
      generatePassword: (options) => widget.access.generate(revision, options),
      onGeneratingChanged: (value) => generating = value,
      groupName: location.label ?? '密码库根目录',
      locationSegments: location.segments,
      onChooseGroup: rootGroup == null ? null : chooseGroup,
      canUndo: historyState.canUndo,
      canRedo: historyState.canRedo,
      onUndo: () => restore(history.undo(snapshot())),
      onRedo: () => restore(history.redo()),
      onDraftChanged: record,
      onAddTotp: addTotp,
      onMoveField: (index, delta) {
        final next = index + delta;
        if (next < 0 || next >= fields.length) return;
        setState(() => fields.insert(next, fields.removeAt(index)));
        record(immediate: true);
      },
      attachments: [for (final attachment in attachments) attachment.toMap()],
      attachmentTotal: attachmentTotal,
      loadingMoreAttachments: loadingMoreAttachments,
      onLoadMoreAttachments: loadMoreAttachments,
      addedAttachments: [for (final attachment in added) attachment.toMap()],
      onAddAttachment: draftWriteAccess is AttachmentWriteAccess
          ? () => changeAttachment()
          : null,
      onRemoveAddedAttachment: (token) => changeAttachment(removeToken: token),
      removedAttachments: removed,
      onToggleAttachmentRemoval: (name) => setState(() {
        draftAttachments = draftAttachments.toggleRemoval(name);
      }),
      tags: tags,
      onTagsChanged: (value) {
        setState(() => form = form.copyWith(tags: value));
        record(immediate: true);
      },
    );
  }
}
