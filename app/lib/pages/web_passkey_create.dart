import 'dart:async';

import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:material_ui/material_ui.dart';

import '../host/effect_host.dart';
import '../src/rust/api/passkey.dart';
import '../src/rust/api/ui.dart';
import '../theme/theme.dart';
import '../ui/glyphs.dart';
import '../ui/ui.dart';
import 'passkey_flow_views.dart';

class WebPasskeyCreatePresenter {
  WebPasskeyCreatePresenter({
    required this._host,
    required this._contextGetter,
    required this._canPresent,
    WebPasskeyCreateView? Function()? readCreate,
  }) : _readCreate = readCreate ?? autofillWebPasskeyCreateView;

  final EffectHost _host;
  final BuildContext? Function() _contextGetter;
  final bool Function() _canPresent;
  final WebPasskeyCreateView? Function() _readCreate;
  PopupRoute<void>? _route;
  String? _displayedId;
  bool _queued = false;
  bool _disposed = false;

  void schedule() {
    if (_disposed || _queued || (_route == null && _readCreate() == null)) {
      return;
    }
    _queued = true;
    scheduleMicrotask(() {
      _queued = false;
      if (_disposed) return;
      final context = _contextGetter();
      if (context != null && context.mounted) unawaited(_present());
    });
  }

  Future<void> _present() async {
    if (_disposed) return;
    final view = _readCreate();
    final route = _route;
    if (route != null) {
      if (view?.sessionId != _displayedId) removeRouteSafely(route);
      return;
    }
    if (view == null || !_canPresent()) return;
    final context = _contextGetter();
    if (context == null || !context.mounted) return;
    final dialog = KModalRoute<void>(
      context: context,
      barrierDismissible: false,
      sheetTransition: MediaQuery.sizeOf(context).width < KBreakpoint.medium,
      builder: (routeContext) => WebPasskeyCreateDialog(
        initial: view,
        host: _host,
        readCreate: _readCreate,
        onClose: () {
          if (routeContext.mounted) Navigator.of(routeContext).pop();
        },
      ),
    );
    final id = view.sessionId;
    _displayedId = id;
    _route = dialog;
    try {
      await Navigator.of(context).push(dialog);
    } finally {
      if (identical(_route, dialog)) {
        _route = null;
        _displayedId = null;
      }
      if (!_disposed &&
          (_contextGetter()?.mounted ?? false) &&
          _readCreate()?.sessionId != id) {
        schedule();
      }
    }
  }

  void dispose() {
    if (_disposed) return;
    _disposed = true;
    final route = _route;
    _route = null;
    _displayedId = null;
    scheduleSafeRouteRemoval(route);
  }
}

class WebPasskeyCreateDialog extends StatefulWidget {
  const WebPasskeyCreateDialog({
    super.key,
    required this.initial,
    required this.host,
    required this.onClose,
    this.readCreate,
  });

  final WebPasskeyCreateView initial;
  final EffectHost host;
  final VoidCallback onClose;
  final WebPasskeyCreateView? Function()? readCreate;

  @override
  State<WebPasskeyCreateDialog> createState() => _WebPasskeyCreateDialogState();
}

class _WebPasskeyCreateDialogState extends State<WebPasskeyCreateDialog>
    with WidgetsBindingObserver {
  final _flowKey = GlobalKey<PasskeyCreateFlowViewState>();
  late WebPasskeyCreateView _view;
  late final StreamSubscription<void> _updates;
  bool _busy = false;
  bool _closed = false;
  String? _inlineError;

  bool get _saving => _view.phase is WebPasskeyCreatePhaseView_Saving;

  @override
  void initState() {
    super.initState();
    _view = widget.initial;
    WidgetsBinding.instance.addObserver(this);
    _updates = widget.host.changes.listen((_) {
      if (mounted && !_closed && !_busy) _reload();
    });
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    _updates.cancel();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed && !_busy) _reload();
  }

  void _leave() {
    if (_closed) return;
    _closed = true;
    widget.onClose();
  }

  void _reload() {
    if (_closed || !mounted) return;
    final next = (widget.readCreate ?? autofillWebPasskeyCreateView)();
    if (next == null || next.sessionId != _view.sessionId) {
      _leave();
      return;
    }
    setState(() => _view = next);
  }

  Future<void> _act(
    CommandResultView Function() action, {
    bool leave = false,
  }) async {
    if (_busy || _closed) return;
    setState(() {
      _busy = true;
      _inlineError = null;
    });
    try {
      final reply = action();
      if (!leave) _reload();
      await widget.host.run(reply);
    } on PasskeySessionErrorView catch (error) {
      if (mounted) {
        setState(() => _inlineError = passkeySessionErrorText(error));
      }
    } on Object {
      if (mounted) {
        setState(() => _inlineError = '操作失败，请重试');
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
    if (!mounted || _closed) return;
    if (leave) {
      _leave();
    } else {
      _reload();
    }
  }

  void _escape() {
    if (_saving) return;
    if (_flowKey.currentState?.dismissPendingOverlay() == true) return;
    _dismiss();
  }

  void _dismiss() {
    if (_saving) return;
    unawaited(
      _act(
        () => autofillCancelWebPasskeyCreate(sessionId: _view.sessionId),
        leave: true,
      ),
    );
  }

  void _confirm(PasskeyCreateTargetInput target, bool overwrite) {
    if (_view.phase is! WebPasskeyCreatePhaseView_PendingConfirm ||
        !_view.canSave) {
      return;
    }
    unawaited(
      _act(
        () => autofillConfirmWebPasskeyCreate(
          input: PasskeyCreateConfirmInput(
            sessionId: _view.sessionId,
            target: target,
            overwriteConfirmed: overwrite,
          ),
        ),
      ),
    );
  }

  PasskeyCreatePreviewView get _preview => PasskeyCreatePreviewView(
    sessionId: _view.sessionId,
    rpId: _view.rpId,
    rpName: _view.rpName,
    originLabel: _view.originLabel,
    originVerifiedByBrowser: true,
    username: _view.username,
    userDisplayName: _view.userDisplayName,
    prefillTitle: _view.prefillTitle,
    prefillUsername: _view.prefillUsername,
    prefillUrl: _view.prefillUrl,
    candidates: _view.candidates,
    canSave: _view.canSave || _saving,
    blockReason: _view.blockReason,
  );

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    final active =
        _view.phase is WebPasskeyCreatePhaseView_PendingConfirm || _saving;
    final panel = active
        ? KDialogShell(
            key: const Key('web-passkey-create-active'),
            title: '创建通行密钥',
            subtitle: Text(
              _view.originLabel,
              style: ui.style(
                ui.type.caption,
                color: ui.colors.onSurfaceVariant,
              ),
            ),
            showClose: true,
            closeKey: const Key('autofill-cancel'),
            onClose: _saving ? null : _dismiss,
            scrollable: false,
            expandBody: true,
            bodyPadding: EdgeInsets.zero,
            maxWidth: KLayout.editorMax,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                if (_inlineError case final message?)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(
                      KSpace.lg,
                      KSpace.sm,
                      KSpace.lg,
                      0,
                    ),
                    child: KNotice(
                      key: const Key('web-passkey-inline-error'),
                      tone: KNoticeTone.error,
                      body: message,
                    ),
                  ),
                Expanded(
                  child: PasskeyCreateFlowView(
                    key: _flowKey,
                    preview: _preview,
                    embedded: true,
                    busy: _busy || _saving,
                    saving: _saving,
                    onCancel: _dismiss,
                    onConfirmExisting: (candidate, overwrite) => _confirm(
                      PasskeyCreateTargetInput.existing(
                        entryId: candidate.entryId,
                      ),
                      overwrite,
                    ),
                    onConfirmNewLogin: (title, username, url) => _confirm(
                      PasskeyCreateTargetInput.newLogin(
                        title: title,
                        username: username,
                        url: url,
                      ),
                      false,
                    ),
                  ),
                ),
              ],
            ),
          )
        : KDialogShell(
            key: const Key('web-passkey-create-terminal'),
            title: _view.phase is WebPasskeyCreatePhaseView_Completed
                ? '已保存通行密钥'
                : '未完成通行密钥注册',
            showClose: false,
            onClose: _busy ? null : _dismiss,
            footer: KButton(
              _view.phase is WebPasskeyCreatePhaseView_Completed ? '完成' : '关闭',
              key: const Key('web-passkey-create-dismiss'),
              kind: KButtonKind.primary,
              capsule: true,
              onPressed: _busy ? null : _dismiss,
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              spacing: KSpace.sm,
              children: [
                if (_inlineError case final message?)
                  KNotice(
                    key: const Key('web-passkey-inline-error'),
                    tone: KNoticeTone.error,
                    body: message,
                  ),
                switch (_view.phase) {
                  WebPasskeyCreatePhaseView_Completed() => KNotice(
                    tone: KNoticeTone.info,
                    glyph: Glyph.check,
                    body: '通行密钥已保存到密码库',
                  ),
                  WebPasskeyCreatePhaseView_ReadbackUncertain() =>
                    const KNotice(
                      tone: KNoticeTone.warning,
                      body: '无法确认保存结果，未向网站返回注册结果，请返回密码库检查是否已保存',
                    ),
                  WebPasskeyCreatePhaseView_Failed(:final error) => KNotice(
                    tone: KNoticeTone.error,
                    body: passkeySessionErrorText(error),
                  ),
                  _ => const SizedBox.shrink(),
                },
              ],
            ),
          );
    return PopScope<void>(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _escape();
      },
      child: CallbackShortcuts(
        bindings: {const SingleActivator(LogicalKeyboardKey.escape): _escape},
        child: Focus(autofocus: true, child: panel),
      ),
    );
  }
}
