import 'package:material_ui/material_ui.dart';

import '../host/effect_host.dart';
import '../src/rust/api/session_views.dart';
import '../src/rust/api/workspace_media.dart';
import '../theme/theme.dart';
import '../ui/glyphs.dart';
import '../ui/ui.dart';
import 'access_feedback.dart';
import 'shared/attachment_labels.dart';
import 'shared/entry_visuals.dart';

/// Request emitted by [WorkspaceReaderMedia] to open a history or preview panel.
sealed class ReaderMediaRequest {
  const ReaderMediaRequest(this.entryId, this.origin);

  final String entryId;
  final FocusNode origin;
}

class ReadHistoryRequest extends ReaderMediaRequest {
  const ReadHistoryRequest(
    super.entryId,
    super.origin,
    this.title,
    this.versions,
  );

  final String? title;
  final List<WorkspaceHistoryVersionView> versions;
}

class ReadAttachmentRequest extends ReaderMediaRequest {
  const ReadAttachmentRequest(super.entryId, super.origin, this.attachment);

  final WorkspaceAttachmentView attachment;
}

/// Shared attachment identity row rendered in current and historical entry views.
class WorkspaceAttachmentRow extends StatefulWidget {
  const WorkspaceAttachmentRow({
    super.key,
    required this.attachment,
    this.onPreview,
    this.onExport,
  });

  final WorkspaceAttachmentView attachment;
  final ValueChanged<FocusNode>? onPreview;
  final Future<void> Function()? onExport;

  @override
  State<WorkspaceAttachmentRow> createState() => _WorkspaceAttachmentRowState();
}

class _WorkspaceAttachmentRowState extends State<WorkspaceAttachmentRow> {
  final _previewFocus = FocusNode();
  bool _exporting = false;

  Future<void> _export() async {
    setState(() => _exporting = true);
    try {
      await widget.onExport!();
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  @override
  void dispose() {
    _previewFocus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    final c = ui.colors;
    final file = widget.attachment;
    return Padding(
      padding: EdgeInsets.symmetric(vertical: workspaceFieldRowInset(context)),
      child: Row(
        spacing: KSpace.sm,
        children: [
          workspaceFieldBadge(
            context,
            const IdentityGlyphIcon(IdentityGlyph.paperclip),
            c.orangeC,
            c.onOrangeC,
          ),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                AttachmentName(name: file.name),
                Text(
                  formatAttachmentSize(
                    file.size,
                    slowSaveWarning: file.slowSaveWarning,
                  ),
                  style: ui.style(ui.type.caption, color: c.onSurfaceVariant),
                ),
              ],
            ),
          ),
          if (widget.onPreview case final preview?)
            KIconAction(
              key: const Key('workspace-attachment-preview'),
              style: KIconActionStyle.round,
              label: '预览 ${file.name}',
              glyph: Glyph.eye,
              focusNode: _previewFocus,
              onPressed: () => preview(_previewFocus),
            ),
          if (widget.onExport != null)
            _exporting
                ? const Padding(
                    padding: EdgeInsets.all(KSpace.xs),
                    child: KSpinner(
                      key: Key('workspace-attachment-export-spinner'),
                    ),
                  )
                : KIconAction(
                    key: const Key('workspace-attachment-export'),
                    style: KIconActionStyle.round,
                    label: '保存到本机 ${file.name}',
                    glyph: Glyph.download,
                    preventRepeat: true,
                    onPressed: _export,
                  ),
        ],
      ),
    );
  }
}

/// Runs attachment export via Core and shows a toast on failure.
Future<void> exportWorkspaceAttachment(
  BuildContext context, {
  required EffectHost host,
  required String session,
  required String entryId,
  required String attachmentId,
  String? versionId,
}) async {
  try {
    await host.run(
      workspaceExportAttachment(
        session: session,
        entryId: entryId,
        versionId: versionId,
        attachmentId: attachmentId,
      ),
    );
  } on OpenErrorView catch (error) {
    if (context.mounted) {
      showToast(context, errorText(error), tone: KToastTone.error);
    }
  } on Object {
    if (context.mounted) {
      showToast(context, '附件保存失败', tone: KToastTone.error);
    }
  }
}
