import 'dart:async';

import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/scheduler.dart' show SchedulerBinding;
import 'package:flutter/services.dart'
    show MissingPluginException, PlatformException;
import 'package:material_ui/material_ui.dart';

import '../host/effect_host.dart';
import '../platform/platform_channel.dart';
import '../src/rust/api/access.dart';
import '../src/rust/api/autofill.dart';
import '../src/rust/api/menu.dart' show MenuItemActionView;
import '../src/rust/api/remote.dart';
import '../src/rust/api/session.dart';
import '../src/rust/api/session_views.dart';
import '../src/rust/api/ui.dart' show CommandResultView, UiLaunchIntentView;
import '../theme/theme.dart';
import '../ui/glyphs.dart';
import '../ui/ui.dart';
import 'access_feedback.dart';
import 'app_settings.dart';
import 'app_shell_coordinator.dart';
import 'app_shell_feedback.dart';
import 'autofill_pairing.dart';
import 'create_vault.dart';
import 'native_menu.dart';
import 'remote_sources.dart';
import 'shared/entry_visuals.dart';
import 'shared/workspace_menu_port.dart';
import 'unlock_page.dart';
import 'web_passkey_create.dart';
import 'web_totp_bind.dart';
import 'workspace_view.dart';

export 'access_feedback.dart';

class AppShell extends StatefulWidget {
  const AppShell({
    super.key,
    required this.host,
    required this.platform,
    this.dismissOverlays,
  });
  final EffectHost host;
  final PlatformChannel platform;
  final VoidCallback? dismissOverlays;

  @override
  State<AppShell> createState() => AppShellState();
}

class AppShellState extends State<AppShell> with WidgetsBindingObserver {
  late final AppShellCoordinator _coordinator;
  late final StreamSubscription<void> _updates;
  late final StreamSubscription<EventView> _events;
  late final StreamSubscription<UiLaunchIntentView> _intents;
  GlobalKey<WorkspaceState> _workspaceKey = GlobalKey<WorkspaceState>();
  (String?, Key)? _workspaceIdentity;
  final _nativeMenu = GlobalKey<NativeMenuHostState>();
  final _touchGeneratorFocus = FocusNode();
  late final PairingConfirmationPresenter _pairing;
  late final WebTotpBindPresenter _bind;
  late final WebPasskeyCreatePresenter _passkey;
  MaterialPageRoute<void>? _settingsRoute;
  GlobalKey<AppSettingsPageState>? _settingsPageKey;
  bool? _isCurrentRoute;
  bool _introPlayed = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _coordinator = AppShellCoordinator()..addListener(_onCoordinatorChanged);
    _pairing = PairingConfirmationPresenter(
      host: widget.host,
      contextGetter: () => mounted ? context : null,
      canPresent: () => canRequestClose,
      readPending: () => autofillView().pairing,
    );
    _bind = WebTotpBindPresenter(
      host: widget.host,
      contextGetter: () => mounted ? context : null,
      canPresent: () => canRequestClose,
    );
    _passkey = WebPasskeyCreatePresenter(
      host: widget.host,
      contextGetter: () => mounted ? context : null,
      canPresent: () => canRequestClose,
    );
    _updates = widget.host.changes.listen((_) {
      if (!mounted) return;
      final lockedFromUnlocked = _coordinator.refreshAccess();
      if (supportsBrowserAutofill(defaultTargetPlatform)) {
        _pairing.refresh(autofillView().pairing);
      }
      _bind.schedule();
      _passkey.schedule();
      if (lockedFromUnlocked) {
        _dismissLockedUi();
        _paintWhileHidden();
      }
      _nativeMenu.currentState?.queueRefresh();
    });
    _events = widget.host.events.listen(_onEvent);
    _intents = widget.host.intents.listen(_onLaunchIntent);
    if (supportsBrowserAutofill(defaultTargetPlatform)) {
      FocusManager.instance.addListener(_pairing.schedule);
    }
    FocusManager.instance.addListener(_bind.schedule);
    FocusManager.instance.addListener(_passkey.schedule);
    _coordinator.refreshAccess();
    if (supportsBrowserAutofill(defaultTargetPlatform)) {
      _pairing.refresh(autofillView().pairing);
    }
    _bind.schedule();
    _passkey.schedule();
    final initialIntent = widget.host.takeInitialIntent();
    final pendingNotices = widget.host.takePendingNotices();
    if (initialIntent != null || pendingNotices.isNotEmpty) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        for (final notice in pendingNotices) {
          _onEvent(notice);
        }
        if (initialIntent != null) _onLaunchIntent(initialIntent);
      });
    }
  }

  void _onLaunchIntent(UiLaunchIntentView intent) {
    if (!mounted) return;
    switch (intent) {
      case UiLaunchIntentView.openGenerator:
        _coordinator.openGenerator();
      case UiLaunchIntentView.openMain:
        break;
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final visibility = switch (state) {
      AppLifecycleState.resumed => WindowVisibilityView.foreground,
      AppLifecycleState.inactive => WindowVisibilityView.inactive,
      AppLifecycleState.hidden ||
      AppLifecycleState.paused => WindowVisibilityView.hidden,
      AppLifecycleState.detached => WindowVisibilityView.detached,
    };
    unawaited(
      widget.host.run(
        reportWindowVisibility(
          visibility: visibility,
          pageUnobstructed: _isUnlockPageUnobstructed(),
        ),
      ),
    );
  }

  bool _isUnlockPageUnobstructed() {
    if (!mounted ||
        _coordinator.isUnlocked ||
        _coordinator.creating ||
        _coordinator.generatorOpen ||
        _coordinator.remoteTaskOpen ||
        _settingsRoute != null) {
      return false;
    }
    if (ModalRoute.of(context)?.isCurrent != true) return false;
    if (supportsBrowserAutofill(defaultTargetPlatform) &&
        autofillView().pairing != null) {
      return false;
    }
    return true;
  }

  void _onCoordinatorChanged() {
    if (!mounted) return;
    setState(() {});
    _queueMenuItems();
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final isCurrent = ModalRoute.isCurrentOf(context) == true;
    if (_isCurrentRoute != isCurrent) {
      final wasCurrent = _isCurrentRoute;
      _isCurrentRoute = isCurrent;
      if (wasCurrent != null) {
        if (isCurrent) {
          _pairing.schedule();
          _bind.schedule();
          _passkey.schedule();
        }
        _nativeMenu.currentState?.queueRefresh();
      }
    }
  }

  WorkspaceMenuPort? get _activeWorkspace =>
      _coordinator.isUnlocked ? _workspaceKey.currentState : null;

  AppSettingsPageState? get _currentSettingsPage =>
      _settingsRoute?.isCurrent == true ? _settingsPageKey?.currentState : null;

  bool get hasUnsubmittedInput =>
      _activeWorkspace?.hasUnsubmittedInput == true ||
      _currentSettingsPage?.hasUnsubmittedInput == true;

  bool get _composing =>
      _coordinator.isComposing(_activeWorkspace, focusedEditField);

  NativeMenuContext _menuContext() =>
      _coordinator.buildMenuContext(_activeWorkspace, isComposing: _composing);

  bool get canRequestClose {
    final settings = _currentSettingsPage;
    if (settings != null) {
      return mounted &&
          settings.canRequestClose &&
          _activeWorkspace?.isMenuBusy != true &&
          !_coordinator.creatingBusy;
    }
    return _coordinator.canRequestCloseFor(
      mounted: mounted,
      isCurrentRoute: ModalRoute.of(context)?.isCurrent == true,
      workspace: _activeWorkspace,
      isComposing: _composing,
    );
  }

  Future<bool> runCloseRequest(Future<bool> Function() request) =>
      _currentSettingsPage?.runCloseRequest(request) ?? request();

  void _queueMenuItems() {
    _nativeMenu.currentState?.queueRefresh();
    _pairing.schedule();
    _bind.schedule();
    _passkey.schedule();
  }

  Future<void> _onMenuCommand(MenuItemActionView command) async {
    final focus = FocusManager.instance.primaryFocus?.context;
    if (focus != null) {
      final menu = MenuController.maybeOf(focus);
      if (menu?.isOpen == true) menu!.close();
    }
    final workspace = _activeWorkspace;
    switch (command) {
      case MenuItemActionView.appSettings:
        await _settings();
      case MenuItemActionView.vaultSettings:
        await _settings('vault-general');
      case MenuItemActionView.importVault || MenuItemActionView.exportVault:
        await _settings('vault-transfer');
      case MenuItemActionView.closeWindow:
        await widget.platform.closeWindow();
      case MenuItemActionView.newVault:
        _coordinator.openCreate();
      case MenuItemActionView.openVault:
        _coordinator.prepareOpenVault();
        await _remoteSources();
      case MenuItemActionView.generator:
        _coordinator.openGenerator();
      case MenuItemActionView.newEntry:
        workspace?.beginNewEntry();
      case MenuItemActionView.editEntry:
        workspace?.editSelectedEntry();
      case MenuItemActionView.recycleEntry:
        workspace?.recycleSelectedEntry();
      case MenuItemActionView.save:
        await workspace?.saveActiveDraft();
      case MenuItemActionView.search:
        workspace?.findInEntries();
      case MenuItemActionView.toggleSidebar:
        workspace?.toggleSidebar();
      case MenuItemActionView.undo:
        workspace?.runEditHistory(redo: false);
      case MenuItemActionView.redo:
        workspace?.runEditHistory(redo: true);
      case MenuItemActionView.openMain ||
          MenuItemActionView.lock ||
          MenuItemActionView.quit ||
          MenuItemActionView.cut ||
          MenuItemActionView.copy ||
          MenuItemActionView.paste ||
          MenuItemActionView.delete ||
          MenuItemActionView.selectAll:
        break;
    }
  }

  // A hidden macOS window keeps its last frame. Repaint the locked state now.
  void _paintWhileHidden() {
    final binding = SchedulerBinding.instance;
    if (!binding.framesEnabled) binding.scheduleForcedFrame();
  }

  Future<void> _remoteSources({String? reauthorizeConnectionId}) async {
    if (_coordinator.remoteTaskOpen) return;
    _coordinator.setRemoteTaskOpen(true);
    _nativeMenu.currentState?.queueRefresh();
    RemoteFolderPick? pick;
    try {
      pick = await showRemoteSources(
        context,
        host: widget.host,
        reauthorizeConnectionId: reauthorizeConnectionId,
        onPickLocalFile: reauthorizeConnectionId == null
            ? () => widget.host.submitAccessIntent(
                const AccessIntent(kind: AccessIntentKind.openFile),
              )
            : null,
      );
    } finally {
      if (mounted) {
        _coordinator.finishRemoteTask(createAt: pick);
        _nativeMenu.currentState?.queueRefresh();
      }
    }
  }

  Future<RemoteFolderPick?> _pickRemoteCreateFolder(
    ConnectionSummaryView? initialConnection,
  ) async {
    if (_coordinator.remoteTaskOpen) return null;
    _coordinator.setRemoteTaskOpen(true);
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
        _coordinator.finishRemoteTask();
        _nativeMenu.currentState?.queueRefresh();
      }
    }
  }

  void _onEvent(EventView event) {
    if (!mounted) return;
    switch (event) {
      case EventView_Created():
        _coordinator.handleCreatedEvent();
      case EventView_CreateFailed(:final error, :final keyFile):
        _coordinator.handleCreateFailedEvent(error, keyFile);
      case EventView_Locked(:final reason):
        KStatusToast.dismiss(context);
        _coordinator.handleLockedEvent();
        _dismissLockedUi();
        _paintWhileHidden();
        _nativeMenu.currentState?.queueRefresh();
        final message = lockReasonText(reason);
        if (message != null) KStatusToast.show(context, message);
      default:
        showShellEventToast(
          context,
          event,
          remoteTaskOpen: _coordinator.remoteTaskOpen,
          showCopyToast: _coordinator.shouldShowCopyToast(_activeWorkspace),
          showingRecovery:
              !_coordinator.isUnlocked &&
              (_coordinator.access.recovery != null ||
                  _coordinator.access.target?.unavailableReason != null),
        );
    }
  }

  Future<void> _settings([String? argument]) async {
    final targetPlatform = Theme.of(context).platform;
    if (usesSeparateSettingsWindow(targetPlatform)) {
      final ui = KUi.of(context);
      try {
        await widget.platform.openWindow(
          'settingsMain',
          'settings',
          title: '设置',
          argument: argument,
          initialWidth: KWindow.settingsWidth,
          initialHeight: KWindow.settingsHeight,
          minWidth: KWindow.settingsMinWidth,
          minHeight: KWindow.settingsMinHeight,
          backgroundArgb: ui.colors.surface.toARGB32(),
        );
      } on MissingPluginException {
        if (mounted) {
          KStatusToast.show(context, '当前系统暂不支持设置窗口', tone: KToastTone.error);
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
    final pageKey = GlobalKey<AppSettingsPageState>();
    final route = MaterialPageRoute<void>(
      builder: (_) => AppSettingsPage(
        key: pageKey,
        host: widget.host,
        platform: widget.platform,
        initialArgument: argument,
      ),
    );
    _settingsRoute = route;
    _settingsPageKey = pageKey;
    _coordinator.setSettingsOpen(true);
    _queueMenuItems();
    try {
      await Navigator.of(context).push(route);
    } finally {
      if (identical(_settingsRoute, route)) {
        _settingsRoute = null;
        _settingsPageKey = null;
      }
      _coordinator.setSettingsOpen(false);
      if (mounted) _queueMenuItems();
    }
  }

  void _dismissLockedUi() {
    _dismissSettings();
    widget.dismissOverlays?.call();
  }

  void _dismissSettings() {
    final route = _settingsRoute;
    _settingsRoute = null;
    _settingsPageKey = null;
    removeRouteSafely(route);
  }

  Future<void> _runCreate(Future<CommandResultView> Function() submit) async {
    _coordinator.beginCreating();
    try {
      final reply = await submit();
      if (!mounted) return;
      await widget.host.run(reply);
    } finally {
      if (mounted) _coordinator.finishCreatingIfBusy();
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    final settingsRoute = _settingsRoute;
    _settingsRoute = null;
    _settingsPageKey = null;
    if (settingsRoute != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        removeRouteSafely(settingsRoute);
      });
    }
    FocusManager.instance.removeListener(_pairing.schedule);
    FocusManager.instance.removeListener(_bind.schedule);
    FocusManager.instance.removeListener(_passkey.schedule);
    _pairing.dispose();
    _bind.dispose();
    _passkey.dispose();
    _touchGeneratorFocus.dispose();
    _updates.cancel();
    _events.cancel();
    _intents.cancel();
    _coordinator.removeListener(_onCoordinatorChanged);
    _coordinator.dispose();
    super.dispose();
  }

  Widget _buildBodyPage(KUi ui, AccessView view) {
    if (_coordinator.isUnlocked) {
      final identity = (view.target?.id, _coordinator.unlockFormKey);
      if (identity != _workspaceIdentity) {
        _workspaceIdentity = identity;
        _workspaceKey = GlobalKey<WorkspaceState>();
      }
      return Workspace(
        key: _workspaceKey,
        target: view.target,
        onSettings: _settings,
        onEditMenuChanged: _queueMenuItems,
        host: widget.host,
        onLock: () => widget.host.run(lock()),
      );
    }
    if (_coordinator.creating) {
      return CreateVaultForm(
        key: _coordinator.unlockFormKey,
        host: widget.host,
        busy: _coordinator.creatingBusy,
        error: _coordinator.createError,
        remoteConnections: _coordinator.connections,
        initialDestination: _coordinator.createInitialDestination,
        onPickRemoteFolder: _pickRemoteCreateFolder,
        onSubmit: _runCreate,
        onCancel: _coordinator.cancelCreate,
      );
    }
    if (!_introPlayed && _coordinator.isUnlocked) {
      _introPlayed = true;
    }
    return UnlockPage(
      key: _coordinator.unlockFormKey,
      view: view,
      onTryAutoQuickUnlock: (presentation) =>
          widget.host.run(tryAutoQuickUnlock(presentation: presentation)),
      onAutoQuickUnlockInput: () =>
          unawaited(widget.host.run(reportAutoQuickUnlockInput())),
      isAutoQuickUnlockUnobstructed: _isUnlockPageUnobstructed,
      onIntent: widget.host.submitAccessIntent,
      onRemoteSources: _remoteSources,
      onReauthorizeWebdav: (id) => _remoteSources(reauthorizeConnectionId: id),
      onCreate: () => _coordinator.openCreate(),
      topActions: _buildUnlockTopActions(ui),
      skipSplashHold: widget.host.isReattach || _introPlayed,
    );
  }

  Widget? _buildUnlockTopActions(KUi ui) {
    final showTopActions =
        ui.touch || !hasSystemMenuBar(Theme.of(context).platform);
    if (!showTopActions) return null;
    return Row(
      mainAxisSize: MainAxisSize.min,
      spacing: KSpace.xs,
      children: [
        KIconAction(
          key: const Key('app-generator'),
          focusNode: _touchGeneratorFocus,
          label: '生成密码',
          glyph: Glyph.passwordGenerate,
          style: KIconActionStyle.standard,
          onPressed: _coordinator.openGenerator,
        ),
        KIconAction(
          key: const Key('app-settings'),
          label: '设置',
          glyph: Glyph.settings,
          style: KIconActionStyle.standard,
          onPressed: _settings,
        ),
      ],
    );
  }

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    final unlocked = _coordinator.isUnlocked;
    final generatorOpen = _coordinator.generatorOpen;
    final content = _buildBodyPage(ui, _coordinator.access);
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
      onCommand: _onMenuCommand,
      child: PopScope<Object?>(
        canPop: !generatorOpen,
        onPopInvokedWithResult: (popped, _) {
          if (!popped && generatorOpen) _closeGenerator();
        },
        child: Stack(
          fit: StackFit.expand,
          children: [
            ExcludeFocus(
              excluding: generatorOpen,
              child: ExcludeSemantics(
                excluding: generatorOpen,
                child: scaffold,
              ),
            ),
            if (generatorOpen)
              ...buildShellGeneratorOverlay(
                context: context,
                host: widget.host,
                onClose: _closeGenerator,
              ),
          ],
        ),
      ),
    );
  }

  void _closeGenerator() {
    _coordinator.closeGenerator();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _coordinator.isUnlocked) return;
      if (_touchGeneratorFocus.context != null) {
        _touchGeneratorFocus.requestFocus();
      }
    });
  }
}
