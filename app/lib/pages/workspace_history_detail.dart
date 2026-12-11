import 'package:material_ui/material_ui.dart';

import '../host/effect_host.dart';
import '../src/rust/api/session_views.dart';
import '../src/rust/api/vault.dart';
import '../src/rust/api/workspace_media.dart';
import '../theme/theme.dart';
import '../ui/glyphs.dart';
import '../ui/ui.dart';
import 'access_feedback.dart';
import 'shared/entry_visuals.dart';
import 'workspace_media_requests.dart';
import 'workspace_reader_fields.dart';

/// Formats a history version timestamp into local `YYYY-MM-DD HH:MM`.
String formatHistoryVersionDate(WorkspaceHistoryVersionView version) {
  final stamp = version.modifiedAt;
  if (stamp == null) return '时间未知';
  final date = DateTime.fromMillisecondsSinceEpoch(
    stamp.toInt() * Duration.millisecondsPerSecond,
  );
  String twoDigits(int value) => value.toString().padLeft(2, '0');
  return '${date.year}-${twoDigits(date.month)}-${twoDigits(date.day)} '
      '${twoDigits(date.hour)}:${twoDigits(date.minute)}';
}

/// Detail pane for a single historical entry version inside [WorkspaceHistoryPanel].
class WorkspaceHistoryDetail extends StatefulWidget {
  const WorkspaceHistoryDetail({
    super.key,
    required this.session,
    required this.entryId,
    required this.version,
    required this.host,
    this.hideRevealed = false,
    this.onBack,
    this.onDelete,
    this.clock,
  });

  final String session, entryId;
  final WorkspaceHistoryVersionView version;
  final EffectHost host;
  final VoidCallback? onBack;
  final VoidCallback? onDelete;
  final bool hideRevealed;
  final DateTime Function()? clock;

  @override
  State<WorkspaceHistoryDetail> createState() => _WorkspaceHistoryDetailState();
}

class _WorkspaceHistoryDetailState extends State<WorkspaceHistoryDetail> {
  EntryDetailView? _detail;
  OpenErrorView? _error;
  List<WorkspaceAttachmentView> _attachments = const [];

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant WorkspaceHistoryDetail oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.session != widget.session ||
        oldWidget.entryId != widget.entryId ||
        oldWidget.version.id != widget.version.id) {
      _load();
    }
  }

  void _load() {
    try {
      _detail = workspaceHistoryEntry(
        session: widget.session,
        entryId: widget.entryId,
        versionId: widget.version.id,
      );
      _attachments = workspaceAttachments(
        session: widget.session,
        entryId: widget.entryId,
        versionId: widget.version.id,
      );
      _error = null;
    } on OpenErrorView catch (error) {
      _detail = null;
      _attachments = const [];
      _error = error;
    }
  }

  Widget _buildHeader(KUi ui) => Padding(
    padding: const EdgeInsets.symmetric(
      horizontal: KSpace.lg,
      vertical: KSpace.xs,
    ),
    child: Row(
      spacing: KSpace.sm,
      children: [
        if (widget.onBack case final back?)
          KIconAction(
            key: const Key('workspace-history-back'),
            label: '返回版本列表',
            glyph: Glyph.back,
            onPressed: back,
            autofocus: true,
          ),
        Expanded(
          child: Text(
            formatHistoryVersionDate(widget.version),
            style: ui
                .style(KTypeTokens.workspaceHeading)
                .copyWith(fontFeatures: const [FontFeature.tabularFigures()]),
          ),
        ),
        if (widget.onDelete case final delete?)
          KMenuAnchor(
            adaptiveSheet: true,
            sheetTitle: '版本操作',
            menuChildren: [
              KMenuRow(
                key: const Key('workspace-history-delete'),
                label: '永久删除此版本…',
                destructive: true,
                leading: const GlyphIcon(Glyph.trash),
                onPressed: delete,
              ),
            ],
            builder: (_, menu) => KIconAction(
              key: const Key('workspace-history-actions'),
              label: '历史版本操作',
              glyph: Glyph.more,
              onPressed: menu.open,
            ),
          ),
      ],
    ),
  );

  Widget _buildDetailList(
    BuildContext context,
    KUi ui,
    EntryDetailView detail,
  ) => ListView(
    key: const Key('workspace-history-detail'),
    primary: false,
    padding: const EdgeInsets.symmetric(
      horizontal: KSpace.lg,
      vertical: KSpace.sm,
    ),
    children: [
      ReaderFieldList(
        key: ValueKey((widget.session, widget.entryId, widget.version.id)),
        identity: (widget.session, widget.entryId, widget.version.id),
        fields: detail.fields,
        includeTitle: true,
        hideRevealed: widget.hideRevealed,
        clock: widget.clock,
        onReveal: (key) => workspaceHistoryReveal(
          session: widget.session,
          entryId: widget.entryId,
          versionId: widget.version.id,
          key: key,
        ),
        onCopy: (key) => widget.host.run(
          workspaceHistoryCopy(
            session: widget.session,
            entryId: widget.entryId,
            versionId: widget.version.id,
            key: key,
          ),
        ),
      ),
      if (_attachments.isNotEmpty) ...[
        const SizedBox(height: KSpace.md),
        Text(
          '附件',
          style: ui
              .style(ui.type.control)
              .copyWith(fontWeight: KTypeTokens.medium),
        ),
        const SizedBox(height: KSpace.xs),
        workspaceGlassRows(ui, [
          for (final file in _attachments)
            WorkspaceAttachmentRow(
              key: ValueKey(file.id),
              attachment: file,
              onExport: () => exportWorkspaceAttachment(
                context,
                host: widget.host,
                session: widget.session,
                entryId: widget.entryId,
                versionId: widget.version.id,
                attachmentId: file.id,
              ),
            ),
        ]),
      ],
    ],
  );

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    final detail = _detail;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _buildHeader(ui),
        Expanded(
          child: detail == null
              ? WorkspaceMessage(
                  errorText(_error),
                  retry: () => setState(_load),
                )
              : _buildDetailList(context, ui, detail),
        ),
      ],
    );
  }
}
