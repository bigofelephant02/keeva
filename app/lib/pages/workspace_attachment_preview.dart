import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as engine;

import 'package:material_ui/material_ui.dart';

import '../platform/platform_channel.dart';
import '../src/rust/api/session_views.dart';
import '../src/rust/api/workspace_media.dart';
import '../theme/theme.dart';
import '../ui/glyphs.dart';
import '../ui/ui.dart';
import 'access_feedback.dart';
import 'workspace_media_requests.dart';

class WorkspaceAttachmentPreview extends StatefulWidget {
  const WorkspaceAttachmentPreview({
    super.key,
    required this.request,
    required this.session,
    required this.onClose,
    this.onExport,
  });

  final ReadAttachmentRequest request;
  final String session;
  final VoidCallback onClose;
  final Future<void> Function(BuildContext context)? onExport;

  @override
  State<WorkspaceAttachmentPreview> createState() =>
      _WorkspaceAttachmentPreviewState();
}

class _WorkspaceAttachmentPreviewState
    extends State<WorkspaceAttachmentPreview> {
  String? _text;
  engine.Image? _image;
  OpenErrorView? _error;
  bool _unexpectedError = false;
  bool _loading = true;
  bool _decoding = false;
  bool _decodeFailed = false;
  bool _exporting = false;
  Object? _loadMarker;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
  }

  @override
  void didUpdateWidget(WorkspaceAttachmentPreview oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.request != widget.request ||
        oldWidget.session != widget.session) {
      unawaited(_load());
    }
  }

  Future<void> _load() async {
    final marker = _loadMarker = Object();
    _image?.dispose();
    _image = null;
    _text = null;
    _error = null;
    _unexpectedError = false;
    _loading = true;
    _decoding = false;
    _decodeFailed = false;
    try {
      final preview = await workspaceAttachmentPreview(
        session: widget.session,
        entryId: widget.request.entryId,
        attachmentId: widget.request.attachment.id,
      );
      if (!mounted || !identical(_loadMarker, marker)) {
        if (preview is WorkspaceAttachmentPreviewView_Image) {
          wipeBytes(preview.bytes);
        }
        return;
      }
      switch (preview) {
        case WorkspaceAttachmentPreviewView_Text(:final content):
          setState(() {
            _loading = false;
            _text = content;
          });
        case WorkspaceAttachmentPreviewView_Image(:final bytes):
          setState(() {
            _loading = false;
            _decoding = true;
          });
          await _decode(bytes, marker);
        case null:
          setState(() => _loading = false);
      }
    } on OpenErrorView catch (error) {
      if (!mounted || !identical(_loadMarker, marker)) return;
      setState(() {
        _loading = false;
        _error = error;
      });
    } on Object {
      if (!mounted || !identical(_loadMarker, marker)) return;
      setState(() {
        _loading = false;
        _unexpectedError = true;
      });
    }
  }

  Future<void> _decode(Uint8List bytes, Object marker) async {
    engine.Codec? codec;
    engine.Image? image;
    try {
      codec = await engine.instantiateImageCodec(bytes);
      if (mounted && identical(_loadMarker, marker)) {
        image = (await codec.getNextFrame()).image;
      }
    } on Exception {
      // A recognized image format can still contain damaged encoded data.
    } finally {
      codec?.dispose();
      wipeBytes(bytes);
    }
    if (!mounted || !identical(_loadMarker, marker)) {
      image?.dispose();
      return;
    }
    setState(() {
      _decoding = false;
      _decodeFailed = image == null;
      _image = image;
    });
  }

  @override
  void dispose() {
    _loadMarker = null;
    _image?.dispose();
    super.dispose();
  }

  Widget _content(KUi ui) {
    if (_image case final image?) {
      return Semantics(
        image: true,
        label: widget.request.attachment.name,
        child: ColoredBox(
          color: KColors.light.surface,
          child: InteractiveViewer(
            minScale: 1,
            maxScale: 4,
            child: Padding(
              padding: const EdgeInsets.all(KSpace.md),
              child: RawImage(
                key: const Key('workspace-attachment-image'),
                image: image,
                fit: BoxFit.contain,
              ),
            ),
          ),
        ),
      );
    }
    if (_text case final text?) {
      return SingleChildScrollView(
        key: const Key('workspace-attachment-content'),
        primary: false,
        padding: const EdgeInsets.all(KSpace.lg),
        child: SelectionArea(
          child: Text(text, style: ui.monospace(ui.type.body)),
        ),
      );
    }
    if (_loading) {
      return KeyedSubtree(
        key: const Key('workspace-attachment-loading'),
        child: _status(ui, loading: true, message: '正在读取附件…'),
      );
    }
    if (_decoding) {
      return _status(ui, loading: true, message: '正在加载图片…');
    }
    if (_decodeFailed) {
      return KeyedSubtree(
        key: const Key('workspace-attachment-decode-error'),
        child: _status(ui, message: '无法显示此图片，文件可能已损坏或格式不受支持'),
      );
    }
    final error = _error;
    final failed = error != null || _unexpectedError;
    return _status(
      ui,
      message: error != null
          ? errorText(error)
          : _unexpectedError
          ? '读取附件失败，请重试'
          : '此附件格式暂不支持预览，可保存到本机查看',
      retry: failed ? () => setState(() => unawaited(_load())) : null,
    );
  }

  Future<void> _export() async {
    final onExport = widget.onExport;
    if (onExport == null || _exporting) return;
    setState(() => _exporting = true);
    try {
      await onExport(context);
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  Widget _status(
    KUi ui, {
    bool loading = false,
    required String message,
    VoidCallback? retry,
  }) => Center(
    child: Padding(
      padding: const EdgeInsets.all(KSpace.lg),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        spacing: KSpace.md,
        children: [
          if (loading)
            const KSpinner()
          else
            GlyphIcon(
              Glyph.empty,
              color: ui.colors.onSurfaceVariant,
              size: KIconSize.lg,
            ),
          Semantics(
            liveRegion: !loading,
            child: Text(
              message,
              textAlign: TextAlign.center,
              style: ui.style(
                ui.type.caption,
                color: ui.colors.onSurfaceVariant,
              ),
            ),
          ),
          if (!loading && (retry != null || widget.onExport != null))
            Wrap(
              alignment: WrapAlignment.center,
              spacing: KSpace.sm,
              runSpacing: KSpace.sm,
              children: [
                if (retry != null)
                  KButton(
                    '重试',
                    kind: KButtonKind.tonal,
                    capsule: true,
                    onPressed: retry,
                  ),
                if (widget.onExport != null)
                  KButton(
                    '保存到本机',
                    key: const Key('workspace-attachment-preview-export'),
                    kind: retry == null
                        ? KButtonKind.tonal
                        : KButtonKind.neutral,
                    capsule: true,
                    busy: _exporting,
                    onPressed: _exporting ? null : () => unawaited(_export()),
                  ),
              ],
            ),
        ],
      ),
    ),
  );

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    return KDialogShell(
      title: widget.request.attachment.name,
      maxWidth: KReadMedia.historyWidth,
      maxHeight: KReadMedia.historyHeight,
      scrollable: false,
      expandBody: true,
      showClose: true,
      closeKey: const Key('workspace-media-close'),
      focusClose: true,
      onClose: widget.onClose,
      trailing: widget.onExport != null && (_image != null || _text != null)
          ? KIconAction(
              key: const Key('workspace-attachment-header-export'),
              label: '保存到本机',
              glyph: Glyph.download,
              onPressed: _exporting ? null : () => unawaited(_export()),
            )
          : null,
      child: ClipRRect(
        borderRadius: BorderRadius.circular(KRadius.row),
        child: ColoredBox(color: ui.colors.container, child: _content(ui)),
      ),
    );
  }
}
