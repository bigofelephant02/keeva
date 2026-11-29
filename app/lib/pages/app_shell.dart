import 'dart:async';

import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/services.dart'
    show
        HardwareKeyboard,
        KeyDownEvent,
        KeyEvent,
        LogicalKeyboardKey,
        MissingPluginException,
        UndoDirection,
        UndoManager;
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart'
    show PlatformInt64, PlatformInt64Util;
import 'package:material_ui/material_ui.dart';

import '../host/effect_host.dart';
import '../platform/platform_channel.dart';
import '../src/rust/api/access.dart';
import '../src/rust/api/session.dart';
import '../src/rust/api/totp.dart';
import '../src/rust/api/vault.dart';
import '../src/rust/api/workspace.dart';
import '../src/rust/api/workspace_draft.dart';
import '../src/rust/api/workspace_media.dart';
import '../src/rust/api/workspace_save.dart';
import '../src/rust/api/workspace_structure.dart';
import '../theme/theme.dart';
import '../ui/glyphs.dart';
import '../ui/ui.dart';
import 'access_feedback.dart';
import 'app_settings.dart';
import 'create_vault.dart';
import 'draft_save_feedback.dart';
import 'password_generator.dart';
import 'unlock_page.dart';

export 'access_feedback.dart';

part 'workspace_view.dart';
part 'workspace_structure.dart';
part 'workspace_library_settings.dart';
part 'workspace_library_credentials.dart';
part 'workspace_navigation.dart';
part 'workspace_list.dart';
part 'workspace_reader.dart';
part 'workspace_reader_fields.dart';
part 'workspace_reader_media.dart';
part 'workspace_totp.dart';
part 'workspace_draft_editor.dart';
part 'workspace_draft_fields.dart';
part 'workspace_draft_panels.dart';
part 'credential_recovery.dart';

class AppShell extends StatefulWidget {
  const AppShell({
    super.key,
    required this.host,
    required this.platform,
    this.closeAuthentication,
  });
  final EffectHost host;
  final PlatformChannel platform;
  final CloseAuthentication? closeAuthentication;

  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> {
  late final StreamSubscription<void> _updates;
  late final StreamSubscription<EventView> _events;
  late final StreamSubscription<String> _menus;
  late AccessView _view;
  CredentialRecoveryChallengeView? _credentialRecovery;
  GlobalKey<_WorkspaceState> _workspaceKey = GlobalKey<_WorkspaceState>();
  (String?, Key)? _workspaceIdentity;
  bool _menuUpdateQueued = false;
  (bool, bool)? _lastMenuItems;
  // Locking also discards the form behind the mobile settings route.
  Key _unlockForm = UniqueKey();
  bool _creating = false;
  bool _creatingBusy = false;
  String? _createError;

  @override
  void initState() {
    super.initState();
    _updates = widget.host.changes.listen((_) {
      if (mounted) setState(_readAccess);
    });
    _events = widget.host.events.listen(_onEvent);
    _menus = widget.platform.menuSelections().listen(_onMenu);
    _readAccess();
    FocusManager.instance.addListener(_queueMenuItems);
  }

  void _readAccess() {
    _view = accessView();
    final issue = _view.issue;
    if (_credentialRecovery != null ||
        issue?.recoveryHold == RecoveryHoldView.candidateAuthentication) {
      _credentialRecovery = credentialRecoveryChallenge();
    }
  }

  bool get _hasNativeEditMenu => defaultTargetPlatform == TargetPlatform.macOS;

  EditableText? get _focusedEditField => FocusManager
      .instance
      .primaryFocus
      ?.context
      ?.findAncestorWidgetOfExactType<EditableText>();

  _WorkspaceState? get _activeWorkspace =>
      _view.phase == AccessPhase.unlocked ? _workspaceKey.currentState : null;

  void _onMenu(String item) {
    if (!mounted) return;
    if (item == 'appSettings') {
      unawaited(_settings());
      return;
    }
    if (!_hasNativeEditMenu) return;
    if (item == 'editMenuOpened') {
      unawaited(_publishMenuItems());
      return;
    }
    if (item != 'undo' && item != 'redo') return;
    final redo = item == 'redo';
    final text = _focusedEditField;
    if (text != null) {
      if (!text.readOnly) {
        UndoManager.client?.handlePlatformUndo(
          redo ? UndoDirection.redo : UndoDirection.undo,
        );
      }
      _queueMenuItems();
    } else {
      _activeWorkspace?._runStructureHistory(redo: redo);
    }
  }

  void _queueMenuItems() {
    if (!_hasNativeEditMenu || _menuUpdateQueued) return;
    _menuUpdateQueued = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _menuUpdateQueued = false;
      if (mounted) unawaited(_publishMenuItems());
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  Future<void> _publishMenuItems() async {
    final field = _focusedEditField;
    final text = field != null && !field.readOnly ? UndoManager.client : null;
    final structure = field == null
        ? _activeWorkspace?._activeStructureHistory()
        : null;
    final state = (
      text?.canUndo ?? structure?.canUndo ?? false,
      text?.canRedo ?? structure?.canRedo ?? false,
    );
    if (state == _lastMenuItems) return;
    _lastMenuItems = state;
    try {
      await widget.platform.setMenuItems({'undo': state.$1, 'redo': state.$2});
    } on MissingPluginException {
      // External widget harnesses can run without a native application menu.
    }
  }

  void _onEvent(EventView event) {
    if (!mounted) return;
    switch (event.kind) {
      case EventKind.created:
        setState(() {
          _creating = false;
          _creatingBusy = false;
          _createError = null;
          _view = accessView();
        });
      case EventKind.createFailed:
        setState(() {
          _creatingBusy = false;
          _createError = errorText(event.error);
        });
      case EventKind.locked:
        KStatusToast.dismiss(context);
        setState(() => _unlockForm = UniqueKey());
        final message = lockReasonText(event.lockReason);
        if (message != null) {
          KStatusToast.show(context, message, atTop: KUi.of(context).touch);
        }
      case EventKind.clipboardCopied:
        KStatusToast.show(context, '已复制');
      case EventKind.clipboardCopyFailed:
        KStatusToast.show(context, '复制失败');
      case EventKind.attachmentExported:
        KStatusToast.show(context, '附件已保存');
      case EventKind.attachmentExportFailed:
        final message = switch (event.outputError) {
          OutputErrorView.alreadyExists => '文件已存在，请选择新的文件名',
          OutputErrorView.unsupported => '此位置不支持安全保存',
          _ => '附件保存失败',
        };
        KStatusToast.show(context, message);
      case EventKind.websiteOpenFailed:
        KStatusToast.show(context, '无法打开网址');
      case EventKind.clipboardCleared:
        KStatusToast.show(context, '剪贴板已清除。');
      default:
        break;
    }
  }

  Future<void> _settings() async {
    if (!KUi.of(context).touch) {
      await widget.platform.openWindow(
        'settingsMain',
        'appSettings',
        title: '设置',
      );
      return;
    }
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => AppSettingsPage(host: widget.host),
      ),
    );
  }

  Future<void> _create(
    String reference,
    String path,
    String name,
    String master,
  ) async {
    setState(() {
      _creatingBusy = true;
      _createError = null;
    });
    await widget.host.run(
      createVault(reference: reference, path: path, name: name, master: master),
    );
  }

  @override
  void didUpdateWidget(AppShell oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.closeAuthentication != widget.closeAuthentication) {
      _view = accessView();
    }
  }

  @override
  void dispose() {
    FocusManager.instance.removeListener(_queueMenuItems);
    _updates.cancel();
    _events.cancel();
    _menus.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    _queueMenuItems();
    final ui = KUi.of(context);
    final unlocked = _view.phase == AccessPhase.unlocked;
    final Widget page;
    if (unlocked) {
      final identity = (_view.target?.id, _unlockForm);
      if (identity != _workspaceIdentity) {
        _workspaceIdentity = identity;
        _workspaceKey = GlobalKey<_WorkspaceState>();
      }
      page = Workspace(
        key: _workspaceKey,
        target: _view.target,
        onSettings: _settings,
        menuSelections: widget.platform.menuSelections(),
        onEditMenuChanged: _hasNativeEditMenu ? _queueMenuItems : null,
        host: widget.host,
        onLock: () => widget.host.run(lock()),
      );
    } else if (_credentialRecovery case final recovery?) {
      page = _CredentialRecoveryRoute(
        key: _unlockForm,
        challenge: recovery,
        vaultName: _view.target?.label ?? '密码库',
        host: widget.host,
        onCancel: widget.closeAuthentication?.onCancel,
      );
    } else if (_creating && widget.closeAuthentication == null) {
      page = Center(
        child: SingleChildScrollView(
          padding: EdgeInsets.all(ui.metrics.pageInset),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: KLayout.authMax),
            child: CreateVaultForm(
              platform: widget.platform,
              busy: _creatingBusy,
              error: _createError,
              onSubmit: _create,
              onCancel: () => setState(() => _creating = false),
            ),
          ),
        ),
      );
    } else {
      page = UnlockPage(
        key: _unlockForm,
        view: _view,
        closeAuthentication: widget.closeAuthentication,
        onIntent: (intent) => widget.host.run(submitAccess(intent: intent)),
        onCreate: () => setState(() {
          _creating = true;
          _createError = null;
        }),
      );
    }
    final scaffold = Scaffold(
      backgroundColor: unlocked ? null : Theme.of(context).colorScheme.surface,
      body: SafeArea(
        child: Stack(
          fit: StackFit.expand,
          children: [
            page,
            if (ui.touch &&
                !_creating &&
                !unlocked &&
                _credentialRecovery == null &&
                widget.closeAuthentication == null)
              Align(
                alignment: Alignment.topRight,
                child: KIconAction(
                  key: const Key('app-settings'),
                  label: '设置',
                  icon: Icons.settings_outlined,
                  onPressed: _settings,
                ),
              ),
          ],
        ),
      ),
    );
    if (!_hasNativeEditMenu) return scaffold;
    return NotificationListener<KTextHistoryChanged>(
      onNotification: (_) {
        _queueMenuItems();
        return true;
      },
      child: scaffold,
    );
  }
}
