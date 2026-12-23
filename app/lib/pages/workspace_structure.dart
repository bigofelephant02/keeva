import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../host/effect_host.dart';
import '../src/rust/api/workspace_save.dart';
import '../src/rust/api/workspace_structure.dart';
import '../theme/theme.dart';
import '../ui/glyphs.dart';
import '../ui/ui.dart';
import 'access_feedback.dart';
import 'draft_save_feedback.dart';
import 'workspace_controller_operations.dart';
import 'workspace_structure_menus.dart';

export 'workspace_structure_menus.dart'
    show
        EntryStructureMenu,
        GroupStructureMenu,
        StructureMenu,
        StructureRequest,
        structureSuccessText;

extension on StructureDestinationChoiceView {
  String get label => isRoot ? '密码库根目录' : name;
}

String _structureIssueText(StructureIssueView error) => switch (error.kind) {
  StructureIssueKindView.access => errorText(error.access),
  StructureIssueKindView.writeRestricted => '当前密码库为只读，无法编辑',
  StructureIssueKindView.invalidName => '请输入有效的分组名称（不能为空或超出长度限制）',
  StructureIssueKindView.empty => '回收站为空',
  StructureIssueKindView.limit => '操作超出密码库容量限制，请精简后重试',
  StructureIssueKindView.noChanges => '没有修改',
  StructureIssueKindView.illegalDestination ||
  StructureIssueKindView.chooseDestination => '请选择可用的目标分组',
  _ => '操作已失效',
};

String structureConfirmationDetail(StructurePreviewView preview) {
  final permanent = preview.action != StructureActionView.trash;
  final empty = preview.action == StructureActionView.emptyRecycle;
  final groups = preview.impact?.groups ?? BigInt.zero;
  final entries = preview.impact?.entries ?? BigInt.zero;
  final hasGroups = groups > BigInt.zero;
  final hasEntries = entries > BigInt.zero;
  final target = switch ((hasGroups, hasEntries)) {
    (true, true) => '$groups 个分组和 $entries 个条目',
    (true, false) => '$groups 个分组',
    (false, true) => '$entries 个条目',
    (false, false) => null,
  };
  if (permanent) {
    if (empty) {
      return target == null
          ? '将永久清空回收站中的全部内容，不可撤销'
          : '将永久清空回收站中的 $target（含历史版本和附件），不可撤销';
    }
    if (target == null) {
      return '将永久删除此项，不可撤销';
    }
    if (hasEntries) {
      return '将永久删除 $target（含历史版本和附件），不可撤销';
    }
    return '将永久删除 $target，不可撤销';
  }
  if (target == null) {
    return '可从回收站恢复';
  }
  return '将把 $target 移入回收站，可随时恢复';
}

class WorkspaceStructureTask extends StatefulWidget {
  const WorkspaceStructureTask({
    super.key,
    required this.request,
    required this.session,
    required this.compact,
    required this.host,
    required this.onClose,
    required this.onSaved,
  });
  final StructureRequest request;
  final String session;
  final bool compact;
  final EffectHost host;
  final VoidCallback onClose;
  final void Function(StructureActionView action, String? restoredTo) onSaved;

  @override
  State<WorkspaceStructureTask> createState() => WorkspaceStructureTaskState();
}

class WorkspaceStructureTaskState extends State<WorkspaceStructureTask> {
  late final _name = TextEditingController(text: widget.request.initialName);
  StructurePreviewView? _preview;
  StructureDestinationPageView? _targets;
  String? _issue;
  String? _submittedDestination;
  bool _saving = false;
  bool _canRetrySave = false;
  bool _submitBlocked = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (widget.request.nameTitle == null) _prepare();
    });
  }

  void _prepare() {
    final request = widget.request;
    final intent = request.intent;
    try {
      final preview = workspacePreviewStructure(
        session: widget.session,
        intent: request.nameTitle == null
            ? intent
            : StructureIntentView(
                kind: intent.kind,
                group: intent.group,
                name: _name.text,
              ),
      );
      setState(() {
        _preview = preview;
        _issue = null;
      });
      if (preview.destination == StructureDestinationKindView.choose) {
        _loadTargets();
      } else if (!preview.needsConfirmation) {
        unawaited(_submit());
      }
    } on StructureIssueView catch (error) {
      setState(() => _issue = _structureIssueText(error));
    }
  }

  void _loadTargets([String? parent]) {
    try {
      final result = workspaceStructureDestinations(
        session: widget.session,
        reference: _preview!.reference,
        parent: parent,
      );
      setState(() {
        _targets = result;
        _issue = null;
        _canRetrySave = false;
      });
    } on StructureIssueView catch (error) {
      setState(() => _issue = _structureIssueText(error));
    }
  }

  Future<void> _submit({String? destination}) async {
    final preview = _preview;
    if (_saving || _submitBlocked || preview == null) return;
    final selected = _targets?.current;
    final target =
        preview.fixedDestination ??
        (selected?.id == destination ? selected : null);
    setState(() {
      _saving = true;
      _issue = null;
      _canRetrySave = false;
      _submittedDestination = destination;
    });
    try {
      final result = await widget.host.run(
        workspaceCommitStructure(
          session: widget.session,
          reference: preview.reference,
          decision: StructureDecisionView(
            confirmed: preview.needsConfirmation,
            destination: destination,
          ),
        ),
      );
      if (!mounted) return;
      if (saveResult(result) is! SaveEventView_StructureSaved) {
        throw saveIssue(result);
      }
      _preview = null;
      widget.onSaved(
        preview.action,
        preview.action == StructureActionView.restore ? target?.label : null,
      );
    } on DraftSaveIssueView catch (issue) {
      if (mounted) {
        final retryable = draftSaveIssueRetryable(issue: issue);
        setState(() {
          _issue = workspaceOperationErrorText(issue);
          _canRetrySave = retryable;
          _submitBlocked = !retryable;
        });
      }
    } on Object catch (error) {
      if (mounted) {
        setState(() {
          _issue = workspaceOperationErrorText(error);
          _canRetrySave = false;
          _submitBlocked = true;
        });
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  void cancel() {
    if (_saving) return;
    if (_preview case final preview?) {
      try {
        workspaceCancelStructurePreview(
          session: widget.session,
          reference: preview.reference,
        );
      } on StructureIssueView {
        // The Core already invalidated this reference.
      }
    }
    widget.onClose();
  }

  @override
  void dispose() {
    _name.dispose();
    super.dispose();
  }

  Widget _cancelButton({bool autofocus = false}) => KButton(
    '取消',
    key: const Key('workspace-structure-cancel'),
    autofocus: autofocus,
    capsule: true,
    onPressed: _saving ? null : cancel,
  );

  Widget _footerActions(List<Widget> actions) => Wrap(
    alignment: WrapAlignment.end,
    spacing: KSpace.sm,
    runSpacing: KSpace.sm,
    children: actions,
  );

  Widget _targetPicker(StructurePreviewView preview) {
    final targets = _targets!;
    final restore = preview.action == StructureActionView.restore;
    final title = restore
        ? '选择恢复位置'
        : widget.request.intent.object?.kind == StructureObjectKindView.group
        ? '移动分组'
        : '移动条目';
    final current = targets.current;
    final ui = KUi.of(context);
    final select = KButton(
      _canRetrySave
          ? '重试'
          : restore
          ? '恢复到这里'
          : '移到这里',
      key: const Key('workspace-structure-select'),
      kind: KButtonKind.primary,
      capsule: true,
      busy: _saving,
      onPressed: (_canRetrySave || (current.canSelect && !_submitBlocked))
          ? () => _submit(
              destination: _canRetrySave ? _submittedDestination : current.id,
            )
          : null,
    );
    final blockedReason =
        _issue ?? (!current.canSelect ? '当前分组不可作为目标位置' : null);
    return KDialogShell(
      title: title,
      compact: widget.compact,
      scrollable: false,
      maxHeight: KReadMedia.historyHeight,
      maxWidth: widget.compact ? double.infinity : KLayout.dialogMax,
      showClose: false,
      onClose: _saving || _submitBlocked ? null : cancel,
      trailing: widget.compact ? _cancelButton(autofocus: true) : null,
      footer: widget.compact
          ? select
          : _footerActions([_cancelButton(autofocus: true), select]),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          _targetPickerCurrentRow(ui, targets),
          if (blockedReason case final message?)
            Padding(
              padding: const EdgeInsets.only(top: KSpace.xs),
              child: Semantics(
                liveRegion: true,
                child: Text(
                  message,
                  style: ui.style(
                    ui.type.caption,
                    color: _issue != null
                        ? ui.colors.error
                        : ui.colors.onSurfaceVariant,
                  ),
                ),
              ),
            ),
          if (targets.children.isNotEmpty) ...[
            const SizedBox(height: KSpace.xs),
            Flexible(
              child: ListView.separated(
                primary: false,
                shrinkWrap: targets.children.length <= 12,
                itemCount: targets.children.length,
                separatorBuilder: (_, _) => const SizedBox(height: KSpace.xs),
                itemBuilder: (context, index) {
                  final group = targets.children[index];
                  return _WorkspaceGroupPickerRow(
                    key: Key('workspace-structure-target-${group.id}'),
                    name: group.name,
                    minHeight: KControlShared.moveGroupRow,
                    showChevron: group.hasChildren,
                    onPressed: _saving || _submitBlocked
                        ? null
                        : () => _loadTargets(group.id),
                  );
                },
              ),
            ),
          ],
        ],
      ),
    );
  }

  Widget _targetPickerCurrentRow(
    KUi ui,
    StructureDestinationPageView targets,
  ) => ConstrainedBox(
    constraints: BoxConstraints(minHeight: KControlMetrics.touch.target),
    child: Row(
      spacing: KSpace.sm,
      children: [
        if (!targets.current.isRoot)
          KIconAction(
            key: const Key('workspace-structure-parent'),
            label: '上一级',
            glyph: Glyph.back,
            onPressed: _saving || _submitBlocked
                ? null
                : () => _loadTargets(targets.parent),
          ),
        Expanded(
          child: Text(
            targets.current.label,
            style: ui.style(KTypeTokens.workspaceHeading),
          ),
        ),
      ],
    ),
  );

  Widget _buildNameDialog(String title) {
    final create =
        widget.request.intent.kind == StructureIntentKindView.createGroup;
    return KDialogShell(
      title: title,
      maxWidth: KLayout.groupDialogMax,
      bodyPadding: const EdgeInsets.fromLTRB(
        KSpace.lg,
        KSpace.lg,
        KSpace.lg,
        KSpace.xs,
      ),
      showClose: false,
      footer: _footerActions([
        _cancelButton(),
        KButton(
          create ? '创建' : '保存',
          capsule: true,
          kind: KButtonKind.primary,
          onPressed: _name.text.trim().isEmpty ? null : _prepare,
        ),
      ]),
      child: KField(
        label: '分组名称',
        reserveValidationSpace: false,
        fieldKey: const Key('workspace-structure-name'),
        controller: _name,
        autofocus: true,
        error: _issue,
        onChanged: (_) => setState(() => _issue = null),
        onSubmitted: (_) {
          if (_name.text.trim().isNotEmpty) _prepare();
        },
      ),
    );
  }

  Widget _buildConfirmation(StructurePreviewView preview) {
    final permanent = preview.action != StructureActionView.trash;
    final empty = preview.action == StructureActionView.emptyRecycle;
    return KConfirmation(
      title: empty
          ? '清空回收站？'
          : permanent
          ? '永久删除？'
          : '移入回收站？',
      subject: preview.name,
      detail: structureConfirmationDetail(preview),
      cancel: '取消',
      action: empty
          ? '清空回收站'
          : permanent
          ? '永久删除'
          : '移入回收站',
      danger: permanent,
      onCancel: cancel,
      onAction: () => _submit(),
    );
  }

  Widget _buildStatusDialog(
    BuildContext context,
    StructurePreviewView? preview,
  ) {
    final ui = KUi.of(context);
    final isSavePhase =
        preview != null &&
        preview.destination != StructureDestinationKindView.choose;
    final showRetry =
        _issue != null && preview != null && (!isSavePhase || _canRetrySave);
    final busyTitle = switch (preview?.action) {
      StructureActionView.deletePermanently => '正在删除…',
      StructureActionView.emptyRecycle => '正在清空回收站…',
      StructureActionView.trash => '正在移入回收站…',
      StructureActionView.restore => '正在恢复…',
      StructureActionView.move => '正在移动…',
      _ => '正在保存…',
    };
    final idleTitle = preview == null
        ? '正在准备…'
        : preview.destination == StructureDestinationKindView.choose
        ? '正在读取分组…'
        : '正在准备…';
    return KDialogShell(
      title: _saving
          ? busyTitle
          : _issue == null
          ? idleTitle
          : isSavePhase
          ? '保存失败'
          : '操作失败',
      compact: widget.compact,
      showClose: false,
      footer: _footerActions([
        _cancelButton(),
        if (showRetry)
          KButton(
            isSavePhase ? '重试保存' : '重试读取分组',
            kind: KButtonKind.primary,
            onPressed: isSavePhase
                ? () => _submit(destination: _submittedDestination)
                : _loadTargets,
          ),
      ]),
      child: Row(
        spacing: KSpace.sm,
        children: [
          if (_issue == null)
            const KSpinner(key: Key('workspace-structure-saving-spinner')),
          Expanded(
            child: Text(
              _issue ?? '请稍候',
              style: ui.style(
                ui.type.caption,
                color: _issue == null
                    ? ui.colors.onSurfaceVariant
                    : ui.colors.error,
              ),
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final preview = _preview;
    if (widget.request.nameTitle case final title? when preview == null) {
      return _buildNameDialog(title);
    }
    if (preview != null && _targets != null) return _targetPicker(preview);
    if (preview != null &&
        preview.needsConfirmation &&
        !_saving &&
        _issue == null) {
      return _buildConfirmation(preview);
    }
    return _buildStatusDialog(context, preview);
  }
}

class _WorkspaceGroupPickerRow extends StatelessWidget {
  const _WorkspaceGroupPickerRow({
    super.key,
    required this.name,
    this.minHeight,
    required this.showChevron,
    required this.onPressed,
  });

  final String name;
  final double? minHeight;
  final bool showChevron;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) => KMenuRow(
    label: name,
    settingsRow: minHeight == null,
    minHeight: minHeight,
    leading: IdentityGlyphIcon(
      IdentityGlyph.folder,
      color: KUi.of(context).colors.primary,
    ),
    status: showChevron
        ? const RotatedBox(quarterTurns: 3, child: GlyphIcon(Glyph.chevron))
        : null,
    onPressed: onPressed,
  );
}
