import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import '../host/effect_host.dart';
import '../src/rust/api/session_views.dart';
import '../src/rust/api/workspace.dart';
import '../src/rust/api/workspace_media.dart';
import '../theme/theme.dart';
import '../ui/glyphs.dart';
import '../ui/ui.dart';
import 'access_feedback.dart';
import 'workspace_media_requests.dart';
import 'workspace_totp.dart';

export 'workspace_attachment_preview.dart' show WorkspaceAttachmentPreview;
export 'workspace_history_panel.dart'
    show WorkspaceHistoryPanel, WorkspaceHistoryPanelState;
export 'workspace_media_requests.dart'
    show ReadAttachmentRequest, ReadHistoryRequest, ReaderMediaRequest;

/// Current attachments, live TOTP card, and entry history trigger.
class WorkspaceReaderMedia extends StatefulWidget {
  const WorkspaceReaderMedia({
    super.key,
    required this.session,
    required this.entry,
    required this.host,
    required this.onOpen,
    this.clock,
  });

  final String session;
  final BrowseEntryView entry;
  final EffectHost host;
  final ValueChanged<ReaderMediaRequest> onOpen;
  final DateTime Function()? clock;

  @override
  State<WorkspaceReaderMedia> createState() => _WorkspaceReaderMediaState();
}

class _WorkspaceReaderMediaState extends State<WorkspaceReaderMedia> {
  final _historyFocus = FocusNode();
  List<WorkspaceAttachmentView> _attachments = const [];
  List<WorkspaceHistoryVersionView> _versions = const [];
  OpenErrorView? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(covariant WorkspaceReaderMedia oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.session != widget.session ||
        oldWidget.entry.id != widget.entry.id) {
      _load();
    }
  }

  void _load() {
    try {
      final id = widget.entry.id;
      _attachments = workspaceAttachments(session: widget.session, entryId: id);
      _versions = workspaceHistory(session: widget.session, entryId: id);
      _error = null;
    } on OpenErrorView catch (error) {
      _error = error;
    }
  }

  @override
  void dispose() {
    _historyFocus.dispose();
    super.dispose();
  }

  Widget _buildHistoryTrigger(KUi ui, String count) {
    final c = ui.colors;
    final historyRow = ConstrainedBox(
      constraints: BoxConstraints(
        minHeight: math.max(ui.metrics.target, KLayout.historyRowHeight),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: KSpace.sm),
        child: Row(
          spacing: KSpace.sm,
          children: [
            GlyphIcon(
              Glyph.versions,
              size: KIconSize.md,
              color: c.onSurfaceVariant,
            ),
            Expanded(
              child: Text(
                '条目历史',
                style: ui.style(
                  ui.type.body,
                  color: _versions.isEmpty ? c.onSurfaceVariant : c.onSurface,
                ),
              ),
            ),
            Text(
              count,
              style: ui.style(ui.type.caption, color: c.onSurfaceVariant),
            ),
            if (_versions.isNotEmpty)
              RotatedBox(
                quarterTurns: 2,
                child: GlyphIcon(
                  Glyph.back,
                  size: KIconSize.md,
                  color: c.onSurfaceVariant,
                ),
              ),
          ],
        ),
      ),
    );
    return KListAction(
      key: const Key('workspace-history'),
      label: '条目历史，$count',
      focusNode: _historyFocus,
      onPressed: () => widget.onOpen(
        ReadHistoryRequest(
          widget.entry.id,
          _historyFocus,
          widget.entry.title,
          _versions,
        ),
      ),
      child: historyRow,
    );
  }

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    final c = ui.colors;
    final count = '${_versions.length} 个版本';
    return Padding(
      padding: const EdgeInsets.only(top: KSpace.md),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          WorkspaceRelatedCard(
            key: ValueKey(widget.entry.id),
            session: widget.session,
            entryId: widget.entry.id,
            host: widget.host,
            clock: widget.clock,
            attachments: [
              if (_error == null)
                for (final attachment in _attachments)
                  WorkspaceAttachmentRow(
                    key: ValueKey(attachment.id),
                    attachment: attachment,
                    onExport: () => exportWorkspaceAttachment(
                      context,
                      host: widget.host,
                      session: widget.session,
                      entryId: widget.entry.id,
                      attachmentId: attachment.id,
                    ),
                    onPreview: attachment.previewable
                        ? (origin) => widget.onOpen(
                            ReadAttachmentRequest(
                              widget.entry.id,
                              origin,
                              attachment,
                            ),
                          )
                        : null,
                  ),
            ],
          ),
          if (_error case final error?) ...[
            const SizedBox(height: KSpace.sm),
            Text(
              errorText(error),
              style: ui.style(ui.type.caption, color: c.error),
            ),
            const SizedBox(height: KSpace.sm),
            Align(
              alignment: AlignmentDirectional.centerStart,
              child: KButton('重试读取附件和历史', onPressed: () => setState(_load)),
            ),
          ] else if (_versions.isNotEmpty)
            _buildHistoryTrigger(ui, count),
        ],
      ),
    );
  }
}
