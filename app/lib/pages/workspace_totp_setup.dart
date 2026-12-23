import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../host/effect_host.dart';
import '../src/rust/api/access.dart';
import '../src/rust/api/session_views.dart';
import '../src/rust/api/ui.dart';
import '../src/rust/api/workspace_draft.dart';
import '../ui/ui.dart';
import 'draft_save_feedback.dart';
import 'shared/totp_preview_card.dart';
import 'workspace_totp_setup_views.dart';

class TotpSetupDialog extends StatefulWidget {
  const TotpSetupDialog({
    super.key,
    required this.session,
    required this.revision,
    required this.host,
    required this.hasTotp,
    this.nextOperation,
    required this.onApplied,
    required this.onClose,
    this.now,
  });

  final String session;
  final String? revision;
  final EffectHost host;
  final bool hasTotp;
  final BigInt Function()? nextOperation;
  final ValueChanged<DraftView> onApplied;
  final VoidCallback onClose;
  final DateTime Function()? now;

  @override
  State<TotpSetupDialog> createState() => _TotpSetupDialogState();
}

class _TotpSetupDialogState extends State<TotpSetupDialog>
    with WidgetsBindingObserver {
  final _input = TextEditingController();
  final _focus = TotpSetupFocus();
  late final TotpCountdownController _countdown = TotpCountdownController(
    now: widget.now,
    onExpired: _refresh,
  );
  TotpPreviewView? _preview;
  TotpSetupErrorView? _persistentError;
  TotpSetupSourceView? _lastSource;
  String? _inputError;
  String? _inlineError;
  VoidCallback? _releaseDrop;
  FocusNode? _sourceFocus;
  int _flight = 0;
  bool _busy = false,
      _manual = false,
      _revealManual = false,
      _closed = false,
      _disposed = false;

  bool get _desktop => usesDesktopWindows(Theme.of(context).platform);
  bool get _canRead =>
      !_busy &&
      (_persistentError == null ||
          _persistentError == TotpSetupErrorView.screenPermissionDenied);

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _registerDrop();
  }

  void _registerDrop() {
    _releaseDrop = widget.host.pushDropContext(
      DropContextView.totpSetup(
        session: widget.session,
        revision: widget.revision,
      ),
      onDrop: _onDrop,
    );
  }

  @override
  void didUpdateWidget(TotpSetupDialog oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.session == widget.session &&
        oldWidget.revision == widget.revision &&
        identical(oldWidget.host, widget.host)) {
      return;
    }
    _releaseDrop?.call();
    _releaseDrop = null;
    if (!_closed) {
      _resetSetupState();
      // Revoke synchronously in Rust before yielding; run host effects & toast
      // dismissal outside the build phase.
      final oldHost = oldWidget.host;
      final reply = workspaceCancelDraftTotpSetup(session: oldWidget.session);
      scheduleMicrotask(() => _discardRun(oldHost.run(reply)));
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _dismissToast();
      });
      _registerDrop();
    }
  }

  static Future<void> _discardRun(Future<List<EventView>> task) async {
    try {
      await task;
    } on Object {
      // A revoked run must still finish its host receipts. It owns no UI feedback.
    }
  }

  void _cancelRust(String session, EffectHost host) {
    // Revoke synchronously before the effect runner can yield to another dialog.
    final reply = workspaceCancelDraftTotpSetup(session: session);
    unawaited(_discardRun(host.run(reply)));
  }

  void _resetSetupState({bool? manual}) {
    _flight += 1;
    _countdown.stop();
    _preview = null;
    _busy = false;
    _persistentError = null;
    _inputError = null;
    _inlineError = null;
    _input.clear();
    if (manual != null) _manual = manual;
  }

  void _invalidate({
    String? session,
    EffectHost? host,
    bool dismissToast = true,
  }) {
    _resetSetupState();
    if (dismissToast) _dismissToast();
    _cancelRust(session ?? widget.session, host ?? widget.host);
  }

  void _close() {
    if (_closed) return;
    _closed = true;
    _releaseDrop?.call();
    _releaseDrop = null;
    _invalidate();
    widget.onClose();
  }

  @override
  void dispose() {
    _disposed = true;
    WidgetsBinding.instance.removeObserver(this);
    _releaseDrop?.call();
    _releaseDrop = null;
    if (!_closed) {
      _closed = true;
      _invalidate(dismissToast: false);
    }
    _countdown.dispose();
    _preview = null;
    _input.clear();
    _input.dispose();
    _focus.dispose();
    super.dispose();
  }

  void _dismissToast() {
    if (_disposed || !mounted) return;
    KStatusToast.dismiss(context);
  }

  void _showInlineError(String message) {
    if (!mounted || _closed) return;
    setState(() => _inlineError = message);
  }

  bool _owns(int flight, String? revision) =>
      mounted && !_closed && flight == _flight && revision == widget.revision;

  void _startRead() {
    _countdown.stop();
    _dismissToast();
    setState(() {
      _busy = true;
      _manual = false;
      _revealManual = false;
      _preview = null;
      _persistentError = null;
      _inputError = null;
      _inlineError = null;
      _input.clear();
    });
  }

  Future<void> _read(
    CommandResultView Function() request,
    TotpSetupSourceView source,
    FocusNode focus,
  ) async {
    if (!_canRead || _closed) return;
    _sourceFocus = focus;
    _lastSource = source;
    final flight = ++_flight;
    final revision = widget.revision;
    _startRead();
    try {
      await _consumeRun(widget.host.run(request()), flight, revision, source);
    } on TotpSetupErrorView catch (error) {
      if (_owns(flight, revision)) _fail(error, source);
    } on Exception {
      if (_owns(flight, revision)) {
        _fail(TotpSetupErrorView.fileReadFailed, source);
      }
    }
  }

  void _onDrop(Future<List<EventView>> task) {
    if (_closed || !mounted || !_canRead) {
      // Rust receives the drop even when busy. Do not replace the first run.
      unawaited(_discardRun(task));
      return;
    }
    _sourceFocus = _focus.image;
    final flight = ++_flight;
    final revision = widget.revision;
    _startRead();
    unawaited(
      _consumeRun(task, flight, revision, TotpSetupSourceView.dropImage),
    );
  }

  Future<void> _consumeRun(
    Future<List<EventView>> task,
    int flight,
    String? revision,
    TotpSetupSourceView source,
  ) async {
    try {
      final events = await task;
      if (!_owns(flight, revision)) return;
      final status = events.whereType<EventView_TotpSetup>().lastOrNull?.status;
      switch (status) {
        case TotpSetupStatusView_Preview(:final preview):
          _showPreview(preview);
        case TotpSetupStatusView_Failed(:final source, :final error):
          _fail(error, source);
        case TotpSetupStatusView_Cancelled() || null:
          setState(() => _busy = false);
          _restoreSourceFocus();
      }
    } on TotpSetupErrorView catch (error) {
      if (_owns(flight, revision)) _fail(error, source);
    } on Exception {
      if (_owns(flight, revision)) {
        _fail(TotpSetupErrorView.fileReadFailed, source);
      }
    }
  }

  void _beginSource(
    TotpSetupSourceView source,
    FocusNode focus,
    CommandResultView Function(String session, String? revision) api,
  ) => _read(() => api(widget.session, widget.revision), source, focus);

  void _pickImage() => _beginSource(
    TotpSetupSourceView.pickImage,
    _focus.image,
    (s, r) => workspaceBeginDraftTotpPickImage(session: s, revision: r),
  );

  void _pasteImage() => _beginSource(
    TotpSetupSourceView.clipboardImage,
    _focus.paste,
    (s, r) => workspaceBeginDraftTotpClipboardImage(session: s, revision: r),
  );

  void _scanScreen() => _beginSource(
    TotpSetupSourceView.screenCapture,
    _focus.screen,
    (s, r) => workspaceBeginDraftTotpScreenCapture(session: s, revision: r),
  );

  void _captureCamera() => _beginSource(
    TotpSetupSourceView.cameraImage,
    _focus.camera,
    (s, r) => workspaceBeginDraftTotpCameraImage(session: s, revision: r),
  );

  void _pickPhoto() => _beginSource(
    TotpSetupSourceView.photoImage,
    _focus.album,
    (s, r) => workspaceBeginDraftTotpPhotoImage(session: s, revision: r),
  );

  void _restoreSourceFocus() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _closed) return;
      final focus = _sourceFocus ?? _focus.image;
      if (focus.context != null) focus.requestFocus();
    });
  }

  void _cancelRead() {
    if (_closed) return;
    setState(_resetSetupState);
    _dismissToast();
    _cancelRust(widget.session, widget.host);
    _restoreSourceFocus();
  }

  void _reselect() {
    if (_closed) return;
    setState(() => _resetSetupState(manual: false));
    _dismissToast();
    _cancelRust(widget.session, widget.host);
    _restoreSourceFocus();
  }

  void _enterManual() {
    if (!_canRead || _closed) return;
    _sourceFocus = _focus.manual;
    setState(() => _resetSetupState(manual: true));
    _dismissToast();
    _cancelRust(widget.session, widget.host);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && !_closed) _focus.input.requestFocus();
    });
  }

  void _previewManual() {
    if (_busy || _closed || _input.text.trim().isEmpty) return;
    _flight += 1;
    _dismissToast();
    try {
      final preview = workspacePreviewDraftTotpManual(
        session: widget.session,
        revision: widget.revision,
        input: _input.text,
      );
      _input.clear();
      _showPreview(preview);
    } on TotpSetupErrorView catch (error) {
      _fail(error, TotpSetupSourceView.manual);
    }
  }

  void _showPreview(TotpPreviewView preview, {bool focusConfirm = true}) {
    setState(() {
      _busy = false;
      _manual = false;
      _preview = preview;
      _persistentError = null;
      _inputError = null;
      _inlineError = null;
    });
    _countdown.restart(preview.validUntilMs.toInt());
    if (focusConfirm) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted && !_closed && _preview != null) {
          _focus.confirm.requestFocus();
        }
      });
    }
  }

  void _fail(TotpSetupErrorView error, TotpSetupSourceView source) {
    _countdown.stop();
    _lastSource = source;
    final persistent = isPersistentTotpSetupError(error);
    final manualInvalid = source == TotpSetupSourceView.manual && !persistent;
    setState(() {
      _busy = false;
      _preview = null;
      _persistentError = persistent ? error : null;
      _inputError = manualInvalid ? totpSetupErrorText(error, source) : null;
      _inlineError = (!persistent && !manualInvalid)
          ? totpSetupErrorText(error, source)
          : null;
      _manual = manualInvalid;
    });
    if (manualInvalid) {
      _focus.input.requestFocus();
    } else if (!persistent) {
      _restoreSourceFocus();
    }
  }

  void _refresh() {
    final preview = _preview;
    if (preview == null || _closed) return;
    try {
      _showPreview(
        workspaceRefreshDraftTotpPreview(
          session: widget.session,
          revision: widget.revision,
          candidate: preview.candidate,
        ),
        focusConfirm: false,
      );
    } on TotpSetupErrorView catch (error) {
      _fail(error, preview.source);
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (_closed) return;
    _countdown.handleLifecycleState(state);
  }

  void _confirm() {
    final preview = _preview;
    if (_closed || _busy || preview == null) return;
    try {
      final revision = widget.revision;
      final draft = revision == null
          ? workspaceBeginDraftFromTotpCandidate(
              session: widget.session,
              candidate: preview.candidate,
            )
          : workspaceConfirmDraftTotpCandidate(
              session: widget.session,
              revision: revision,
              operation: widget.nextOperation!(),
              candidate: preview.candidate,
            );
      // Confirmation consumed the candidate. Disposing must not cancel a new run.
      _closed = true;
      _flight += 1;
      _countdown.stop();
      _preview = null;
      _releaseDrop?.call();
      _releaseDrop = null;
      _dismissToast();
      widget.onApplied(draft);
      if (revision != null) widget.onClose();
    } on DraftIssueView catch (error) {
      if (error.kind == DraftIssueKindView.stale) {
        _fail(TotpSetupErrorView.staleRevision, preview.source);
      } else if (error.kind == DraftIssueKindView.busy) {
        _fail(TotpSetupErrorView.busy, preview.source);
      } else {
        _countdown.stop();
        setState(() {
          _preview = null;
          _busy = false;
        });
        _showInlineError(draftIssueText(error.kind));
      }
    } on TotpSetupErrorView catch (error) {
      _fail(error, preview.source);
    }
  }

  @override
  Widget build(BuildContext context) => TotpSetupPanel(
    hasTotp: widget.hasTotp,
    desktop: _desktop,
    busy: _busy,
    manual: _manual,
    revealManual: _revealManual,
    canRead: _canRead,
    preview: _preview,
    countdown: _countdown,
    persistentError: _persistentError,
    lastSource: _lastSource,
    inputError: _inputError,
    inlineError: _inlineError,
    inputController: _input,
    inputFocus: _focus.input,
    confirmFocus: _focus.confirm,
    sources: TotpSetupSources(
      desktop: _desktop,
      canRead: _canRead,
      imageFocus: _focus.image,
      pasteFocus: _focus.paste,
      screenFocus: _focus.screen,
      cameraFocus: _focus.camera,
      albumFocus: _focus.album,
      manualFocus: _focus.manual,
      onPickImage: _pickImage,
      onPasteImage: _pasteImage,
      onScanScreen: _scanScreen,
      onCaptureCamera: _captureCamera,
      onPickPhoto: _pickPhoto,
      onEnterManual: _enterManual,
    ),
    onClose: _close,
    onPasteShortcut: _pasteImage,
    onReselect: _reselect,
    onConfirm: _confirm,
    onPreviewManual: _previewManual,
    onManualInputChanged: () => setState(() => _inputError = null),
    onToggleRevealManual: () => setState(() => _revealManual = !_revealManual),
    onCancelRead: _cancelRead,
  );
}
