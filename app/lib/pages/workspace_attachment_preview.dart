import 'dart:async';
import 'dart:typed_data';
import 'dart:ui' as engine;

import 'package:material_ui/material_ui.dart';

import '../platform/platform_channel.dart';
import '../src/rust/api/session_views.dart';
import '../src/rust/api/workspace_media.dart';
import '../theme/theme.dart';
import '../ui/ui.dart';
import 'access_feedback.dart';
import 'shared/entry_visuals.dart';
import 'workspace_media_requests.dart';

/// Standalone modal dialog previewing an attachment asynchronously via Core.
class WorkspaceAttachmentPreview extends StatefulWidget {
  const WorkspaceAttachmentPreview({
    super.key,
    required this.request,
    required this.session,
    required this.onClose,
  });

  final ReadAttachmentRequest request;
  final String session;
  final VoidCallback onClose;

  @override
  State<WorkspaceAttachmentPreview> createState() =>
      _WorkspaceAttachmentPreviewState();
}

class _WorkspaceAttachmentPreviewState
    extends State<WorkspaceAttachmentPreview> {
  String? _text;
  engine.Image? _image;
  OpenErrorView? _error;
  bool _loading = true;
  bool _decoding = false;
  bool _decodeFailed = false;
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
        child: Padding(
          padding: const EdgeInsets.all(KSpace.md),
          child: RawImage(
            key: const Key('workspace-attachment-image'),
            image: image,
            fit: BoxFit.contain,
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
      return const KeyedSubtree(
        key: Key('workspace-attachment-loading'),
        child: WorkspaceMessage('正在加载预览'),
      );
    }
    if (_decoding) return const WorkspaceMessage('正在加载图片');
    if (_decodeFailed) {
      return const KeyedSubtree(
        key: Key('workspace-attachment-decode-error'),
        child: WorkspaceMessage('无法显示此图片'),
      );
    }
    final error = _error;
    return WorkspaceMessage(
      error == null ? '此附件无法预览' : errorText(error),
      retry: error == null ? null : () => setState(() => unawaited(_load())),
    );
  }

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    return KDialogShell(
      title: widget.request.attachment.name,
      maxWidth: KReadMedia.historyWidth,
      maxHeight: KReadMedia.historyHeight,
      scrollable: false,
      expandBody: true,
      showClose: false,
      footer: Align(
        alignment: AlignmentDirectional.centerEnd,
        child: KButton(
          '关闭',
          key: const Key('workspace-media-close'),
          kind: KButtonKind.neutral,
          capsule: true,
          autofocus: true,
          onPressed: widget.onClose,
        ),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(KRadius.row),
        child: ColoredBox(color: ui.colors.container, child: _content(ui)),
      ),
    );
  }
}
