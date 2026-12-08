import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as engine;

import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/scheduler.dart' show SchedulerBinding;
import 'package:flutter/services.dart'
    show
        HardwareKeyboard,
        KeyDownEvent,
        KeyEvent,
        LogicalKeyboardKey,
        MissingPluginException,
        PlatformException;
import 'package:material_ui/material_ui.dart';

import '../host/effect_host.dart';
import '../platform/platform_channel.dart';
import '../src/rust/api/access.dart';
import '../src/rust/api/autofill.dart';
import '../src/rust/api/session.dart';
import '../src/rust/api/remote.dart';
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
import 'draft_save_feedback.dart';
import 'native_menu.dart';
import 'password_generator.dart';
import 'remote_sources.dart';
import 'unlock_page.dart';
import 'vault_info_panel.dart';

export 'access_feedback.dart';

part 'autofill_pairing.dart';
part 'web_totp_bind.dart';
part 'workspace_view.dart';
part 'workspace_structure.dart';
part 'workspace_navigation.dart';
part 'workspace_list.dart';
part 'workspace_reader.dart';
part 'workspace_reader_fields.dart';
part 'workspace_reader_media.dart';
part 'workspace_totp.dart';
part 'workspace_totp_setup.dart';
part 'workspace_draft_editor.dart';
part 'workspace_draft_fields.dart';
part 'workspace_draft_panels.dart';

class AppShell extends StatefulWidget {
  const AppShell({super.key, required this.host, required this.platform});
  final EffectHost host;
  final PlatformChannel platform;

  @override
  State<AppShell> createState() => AppShellState();
}

class AppShellState extends State<AppShell> {
  late final StreamSubscription<void> _updates;
  late final StreamSubscription<EventView> _events;
  late AccessView _view;
  GlobalKey<_WorkspaceState> _workspaceKey = GlobalKey<_WorkspaceState>();
  (String?, Key)? _workspaceIdentity;
  final _nativeMenu = GlobalKey<NativeMenuHostState>();
  late final _pairing = _PairingConfirmation(this);
  late final _bind = _WebTotpBindPresenter(this);
  bool _generator = false;
  MaterialPageRoute<void>? _settingsRoute;
  // Locking also discards any form behind settings.
  Key _unlockForm = UniqueKey();
  bool _creating = false;
  bool _creatingBusy = false;
  String? _createError;
  bool _dropboxEnabled = false;
  List<ConnectionSummaryView> _connections = const [];
  RemoteFolderPick? _createInitialDestination;

  @override
  void initState() {
    super.initState();
    _updates = widget.host.changes.listen((_) {
      if (!mounted) return;
      final wasUnlocked = _view.phase == AccessPhase.unlocked;
      setState(() {
        _readAccess();
        if (wasUnlocked && _view.phase != AccessPhase.unlocked) _resetForms();
      });
      if (wasUnlocked && _view.phase != AccessPhase.unlocked) {
        _dismissSettings();
        _paintWhileHidden();
      }
      _nativeMenu.currentState?.queueRefresh();
    });
    _events = widget.host.events.listen(_onEvent);
    if (defaultTargetPlatform == TargetPlatform.macOS) {
      FocusManager.instance.addListener(_pairing.schedule);
    }
    FocusManager.instance.addListener(_bind.schedule);
    _readAccess();
  }

  void _readAccess() {
    _view = accessView();
    _dropboxEnabled = appSettings().dropboxEnabled;
    _connections = listConnections();
    if (defaultTargetPlatform == TargetPlatform.macOS) {
      _pairing.refresh(autofillView().pairing);
    }
    _bind.schedule();
  }

  void _resetForms() {
    _creating = false;
    _creatingBusy = false;
    _createError = null;
    _createInitialDestination = null;
    _generator = false;
    _unlockForm = UniqueKey();
  }

  _WorkspaceState? get _activeWorkspace =>
      _view.phase == AccessPhase.unlocked ? _workspaceKey.currentState : null;

  bool get hasUnsubmittedInput =>
      _activeWorkspace?._editorKey.currentState?._unaccepted.isNotEmpty ??
      false;

  bool get _composing =>
      hasUnsubmittedInput &&
      _focusedEditField?.controller.value.composing.isCollapsed == false;

  NativeMenuContext _menuContext() {
    final workspace = _activeWorkspace;
    final editor = workspace?._editorKey.currentState;
    return NativeMenuContext(
      window: 'main',
      modal:
          _generator ||
          _settingsRoute != null ||
          _remoteTask ||
          workspace?._menuModal == true,
      busy:
          _creatingBusy ||
          workspace?._undoBusy == true ||
          editor?._busy == true ||
          _composing,
      unsubmitted: hasUnsubmittedInput,
      session: workspace?._start?.session,
      entry: workspace?._selected?.id,
      group: workspace?._scope.kind == ScopeKindView.group
          ? workspace?._scope.value
          : null,
      inRecycle: workspace?._inRecycle ?? false,
    );
  }

  bool get canRequestClose =>
      mounted &&
      !_menuContext().modal &&
      !_creatingBusy &&
      !_composing &&
      ModalRoute.of(context)?.isCurrent == true;

  void _queueMenuItems() {
    _nativeMenu.currentState?.queueRefresh();
    _pairing.schedule();
    _bind.schedule();
  }

  Future<void> _onMenu(String action) async {
    final focus = FocusManager.instance.primaryFocus?.context;
    if (focus != null) {
      final menu = MenuController.maybeOf(focus);
      if (menu?.isOpen == true) menu!.close();
    }
    final workspace = _activeWorkspace;
    switch (action) {
      case 'appSettings':
        await _settings();
      case 'vaultSettings':
        await _settings('vault-general');
      case 'closeWindow':
        await widget.platform.closeWindow();
      case 'newVault':
        setState(() {
          _creating = true;
          _createError = null;
          _createInitialDestination = null;
          _unlockForm = UniqueKey();
        });
      case 'openVault':
        setState(() {
          _creating = false;
          _unlockForm = UniqueKey();
        });
        await widget.host.run(
          submitAccess(
            intent: const AccessIntent(kind: AccessIntentKind.openFile),
          ),
        );
      case 'generator':
        setState(() => _generator = true);
      case 'newEntry':
        workspace?._beginDraft();
      case 'editEntry':
        if (workspace?._selected?.id case final id?) {
          workspace!._beginDraft(entryId: id);
        }
      case 'recycleEntry':
        if (workspace?._selected?.id case final id?) {
          workspace!._openStructure(
            _StructureRequest.entry(StructureIntentKindView.remove, id),
          );
        }
      case 'save':
        await workspace?._editorKey.currentState?._save();
      case 'search':
        workspace?._find();
      case 'toggleSidebar':
        workspace?._toggleSidebar();
      case 'undo':
        workspace?._runEditHistory(redo: false);
      case 'redo':
        workspace?._runEditHistory(redo: true);
    }
  }

  // A hidden macOS window keeps its last frame. Repaint the locked state now.
  void _paintWhileHidden() {
    final binding = SchedulerBinding.instance;
    if (!binding.framesEnabled) binding.scheduleForcedFrame();
  }

  bool _remoteTask = false;

  Future<void> _remoteSources({
    String? reauthorizeConnectionId,
    ConnectionKindView? initialProvider,
  }) async {
    if (_remoteTask) return;
    setState(() => _remoteTask = true);
    _nativeMenu.currentState?.queueRefresh();
    RemoteFolderPick? pick;
    try {
      pick = await showRemoteSources(
        context,
        host: widget.host,
        reauthorizeConnectionId: reauthorizeConnectionId,
        initialProvider: initialProvider,
      );
    } finally {
      if (mounted) {
        setState(() {
          _remoteTask = false;
          _connections = listConnections();
          _dropboxEnabled = appSettings().dropboxEnabled;
          if (pick != null) {
            _creating = true;
            _createError = null;
            _createInitialDestination = pick;
            _unlockForm = UniqueKey();
          }
        });
        _nativeMenu.currentState?.queueRefresh();
      }
    }
  }

  Future<RemoteFolderPick?> _pickRemoteCreateFolder(
    ConnectionSummaryView? initialConnection,
  ) async {
    if (_remoteTask) return null;
    setState(() => _remoteTask = true);
    _nativeMenu.currentState?.queueRefresh();
    try {
      return await showRemoteSources(
        context,
        host: widget.host,
        pickFolderMode: true,
        initialConnection: initialConnection,
      );
    } finally {
      if (mounted) {
        setState(() {
          _remoteTask = false;
          _connections = listConnections();
          _dropboxEnabled = appSettings().dropboxEnabled;
        });
        _nativeMenu.currentState?.queueRefresh();
      }
    }
  }

  void _onEvent(EventView event) {
    if (!mounted) return;
    switch (event) {
      case EventView_Created():
        setState(() {
          _creating = false;
          _creatingBusy = false;
          _createError = null;
          _createInitialDestination = null;
          _view = accessView();
        });
      case EventView_CreateFailed(:final error, :final keyFile):
        setState(() {
          _creatingBusy = false;
          _createError = createFailureText(error, keyFile);
        });
      case EventView_Locked(:final reason):
        KStatusToast.dismiss(context);
        _dismissSettings();
        setState(() {
          _view = accessView();
          _resetForms();
        });
        _paintWhileHidden();
        _nativeMenu.currentState?.queueRefresh();
        final message = lockReasonText(reason);
        if (message != null) {
          KStatusToast.show(context, message);
        }
      case EventView_ClipboardCopied(
        :final source,
        :final field,
        :final clearAfterMs,
      ):
        if (!_generator && _activeWorkspace?.suppressesCopyToast != true) {
          KStatusToast.show(
            context,
            clipboardCopyText(source, field),
            tone: KToastTone.success,
            clearAfter: Duration(milliseconds: clearAfterMs.toInt()),
          );
        }
      case EventView_ClipboardCopyFailed():
        KStatusToast.show(context, '复制失败', tone: KToastTone.error);
      case EventView_AttachmentExported():
        KStatusToast.show(context, '附件已保存', tone: KToastTone.success);
      case EventView_AttachmentExportFailed(:final error):
        final message = switch (error) {
          FileErrorView.alreadyExists => '文件已存在，请选择新的文件名',
          FileErrorView.unsupported => '此位置不支持安全保存',
          _ => '附件保存失败',
        };
        KStatusToast.show(context, message, tone: KToastTone.error);
      case EventView_WebsiteOpenFailed():
        KStatusToast.show(context, '无法打开网址', tone: KToastTone.error);
      case EventView_ClipboardCleared():
        KStatusToast.show(context, '剪贴板已清除', tone: KToastTone.success);
      case EventView_RecentSaveFailed() ||
          EventView_Save(event: SaveEventView_RecentSaveFailed()):
        KStatusToast.show(context, '最近记录未能保存', tone: KToastTone.error);
      case EventView_ConnectionFailed(:final error) ||
          EventView_RemoteBrowseFailed(:final error):
        if (!_remoteTask &&
            error != RemoteErrorView.authExpired &&
            error != RemoteErrorView.networkUnavailable) {
          showToast(context, remoteErrorText(error), tone: KToastTone.error);
        }
      case EventView_ConnectionsChanged() ||
          EventView_RemoteBrowseChanged() ||
          EventView_DropboxAuthCancelled():
        break;
      case EventView_Unlocked() ||
          EventView_Save() ||
          EventView_AttachmentPicker() ||
          EventView_TotpSetup() ||
          EventView_QuickUnlockEnabled() ||
          EventView_QuickUnlockEnableFailed() ||
          EventView_QuickUnlockDisabled() ||
          EventView_QuickUnlockFailed():
        break;
    }
  }

  Future<void> _settings([String? argument]) async {
    if (usesDesktopWindows(Theme.of(context).platform)) {
      try {
        // TODO: 接入 Windows 和 Linux Runner 的原生窗口端口。
        await widget.platform.openWindow(
          'settingsMain',
          'settings',
          title: '设置',
          argument: argument,
        );
      } on MissingPluginException {
        if (mounted) {
          KStatusToast.show(context, '此平台暂不支持设置窗口', tone: KToastTone.error);
        }
      } on PlatformException {
        if (mounted) {
          KStatusToast.show(context, '无法打开设置窗口', tone: KToastTone.error);
        }
      }
      return;
    }
    if (_settingsRoute != null || ModalRoute.of(context)?.isCurrent != true) {
      return;
    }
    final route = MaterialPageRoute<void>(
      builder: (_) => AppSettingsPage(host: widget.host),
    );
    _settingsRoute = route;
    _queueMenuItems();
    try {
      await Navigator.of(context).push(route);
    } finally {
      _settingsRoute = null;
      if (mounted) _queueMenuItems();
    }
  }

  void _dismissSettings() {
    final route = _settingsRoute;
    if (route != null && route.isActive) route.navigator?.removeRoute(route);
  }

  Future<void> _create(
    String name,
    String master,
    bool generateKeyFile,
    CreateDestinationView destination,
  ) async {
    setState(() {
      _creatingBusy = true;
      _createError = null;
    });
    try {
      await widget.host.run(
        createVaultAt(
          name: name,
          master: master,
          generateKeyFile: generateKeyFile,
          destination: destination,
        ),
      );
    } finally {
      if (mounted && _creatingBusy) {
        setState(() => _creatingBusy = false);
      }
    }
  }

  @override
  void dispose() {
    FocusManager.instance.removeListener(_pairing.schedule);
    FocusManager.instance.removeListener(_bind.schedule);
    _pairing.dispose();
    _bind.dispose();
    _updates.cancel();
    _events.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    // A pending pairing waits while the foreground task has a modal route.
    if (ModalRoute.isCurrentOf(context) == true) {
      _pairing.schedule();
      _bind.schedule();
    }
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
        onEditMenuChanged: _queueMenuItems,
        host: widget.host,
        onLock: () => widget.host.run(lock()),
      );
    } else if (_creating) {
      page = CreateVaultForm(
        key: _unlockForm,
        busy: _creatingBusy,
        error: _createError,
        remoteConnections: _connections,
        initialDestination: _createInitialDestination,
        onPickRemoteFolder: _pickRemoteCreateFolder,
        onSubmit: _create,
        onCancel: () => setState(() {
          _creating = false;
          _createInitialDestination = null;
        }),
      );
    } else {
      page = UnlockPage(
        key: _unlockForm,
        view: _view,
        dropboxEnabled: _dropboxEnabled,
        onIntent: widget.host.submitAccessIntent,
        onRemoteSources: _remoteSources,
        onRemoteProvider: (kind) => _remoteSources(initialProvider: kind),
        onReauthorizeWebdav: (id) =>
            _remoteSources(reauthorizeConnectionId: id),
        onCreate: () => setState(() {
          _creating = true;
          _createError = null;
          _createInitialDestination = null;
        }),
      );
    }
    final showTouchSettings = ui.touch && !_creating && !unlocked;
    final chrome = KWindowChrome.directionalPaddingOf(context);
    final Widget content;
    if (showTouchSettings) {
      content = Stack(
        fit: StackFit.expand,
        children: [
          page,
          PositionedDirectional(
            top: KSpace.sm + chrome.top,
            end: KSpace.sm + chrome.end,
            child: KIconAction(
              key: const Key('app-settings'),
              label: '设置',
              glyph: Glyph.settings,
              style: KIconActionStyle.liquidToolbar,
              onPressed: _settings,
            ),
          ),
        ],
      );
    } else {
      content = page;
    }
    final scaffold = KWindowChrome.systemOverlay(
      brightness: Theme.of(context).brightness,
      child: Scaffold(
        resizeToAvoidBottomInset: false,
        body: unlocked
            ? KAmbientCanvas.workspace(child: content)
            : KAmbientCanvas(child: content),
      ),
    );
    return NativeMenuHost(
      key: _nativeMenu,
      platform: widget.platform,
      host: widget.host,
      contextForMenu: _menuContext,
      onAction: _onMenu,
      child: Stack(
        fit: StackFit.expand,
        children: [
          ExcludeFocus(
            excluding: _generator,
            child: ExcludeSemantics(excluding: _generator, child: scaffold),
          ),
          if (_generator) ...[
            KModalScrim(semanticsLabel: '关闭密码生成器', onDismiss: _closeGenerator),
            CallbackShortcuts(
              bindings: {
                const SingleActivator(LogicalKeyboardKey.escape):
                    _closeGenerator,
              },
              child: PasswordGeneratorPanel.standalone(
                host: widget.host,
                compact: MediaQuery.sizeOf(context).width < KBreakpoint.medium,
                onClose: _closeGenerator,
              ),
            ),
          ],
        ],
      ),
    );
  }

  void _closeGenerator() => setState(() => _generator = false);
}
