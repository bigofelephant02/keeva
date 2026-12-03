import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as engine;

import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/services.dart'
    show
        HardwareKeyboard,
        KeyDownEvent,
        KeyEvent,
        LogicalKeyboardKey,
        MissingPluginException,
        PlatformException,
        UndoDirection,
        UndoManager;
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
import 'draft_save_feedback.dart';
import 'password_generator.dart';
import 'unlock_page.dart';
import 'vault_info_panel.dart';

export 'access_feedback.dart';

part 'workspace_view.dart';
part 'workspace_structure.dart';
part 'workspace_navigation.dart';
part 'workspace_list.dart';
part 'workspace_reader.dart';
part 'workspace_reader_fields.dart';
part 'workspace_reader_media.dart';
part 'workspace_totp.dart';
part 'workspace_draft_editor.dart';
part 'workspace_draft_fields.dart';
part 'workspace_draft_panels.dart';

class AppShell extends StatefulWidget {
  const AppShell({super.key, required this.host, required this.platform});
  final EffectHost host;
  final PlatformChannel platform;

  @override
  State<AppShell> createState() => _AppShellState();
}

class _AppShellState extends State<AppShell> {
  late final StreamSubscription<void> _updates;
  late final StreamSubscription<EventView> _events;
  late final StreamSubscription<String> _menus;
  late AccessView _view;
  GlobalKey<_WorkspaceState> _workspaceKey = GlobalKey<_WorkspaceState>();
  (String?, Key)? _workspaceIdentity;
  bool _menuUpdateQueued = false;
  (bool, bool)? _lastMenuItems;
  MaterialPageRoute<void>? _settingsRoute;
  // Locking also discards any form behind settings.
  Key _unlockForm = UniqueKey();
  bool _creating = false;
  bool _creatingBusy = false;
  String? _createError;

  @override
  void initState() {
    super.initState();
    _updates = widget.host.changes.listen((_) {
      if (!mounted) return;
      final wasUnlocked = _view.phase == AccessPhase.unlocked;
      setState(_readAccess);
      if (wasUnlocked && _view.phase != AccessPhase.unlocked) {
        _dismissSettings();
      }
    });
    _events = widget.host.events.listen(_onEvent);
    _menus = widget.platform.menuSelections().listen(_onMenu);
    _readAccess();
    FocusManager.instance.addListener(_queueMenuItems);
  }

  void _readAccess() => _view = accessView();

  bool get _hasNativeEditMenu => defaultTargetPlatform == TargetPlatform.macOS;

  _WorkspaceState? get _activeWorkspace =>
      _settingsRoute == null && _view.phase == AccessPhase.unlocked
      ? _workspaceKey.currentState
      : null;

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
    if (text != null && !_focusedDraftText) {
      if (!text.readOnly) {
        UndoManager.client?.handlePlatformUndo(
          redo ? UndoDirection.redo : UndoDirection.undo,
        );
      }
      _queueMenuItems();
    } else {
      _activeWorkspace?._runEditHistory(redo: redo);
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
    final (bool, bool) state;
    if (field != null && !_focusedDraftText) {
      final text = field.readOnly ? null : UndoManager.client;
      state = (text?.canUndo ?? false, text?.canRedo ?? false);
    } else {
      state = _activeWorkspace?._activeEditHistory() ?? (false, false);
    }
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
    switch (event) {
      case EventView_Created():
        setState(() {
          _creating = false;
          _creatingBusy = false;
          _createError = null;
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
          _creating = false;
          _unlockForm = UniqueKey();
        });
        final message = lockReasonText(reason);
        if (message != null) {
          KStatusToast.show(context, message);
        }
      case EventView_ClipboardCopied(
        :final source,
        :final field,
        :final clearAfterMs,
      ):
        if (_activeWorkspace?.suppressesCopyToast != true) {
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
        KStatusToast.show(context, '剪贴板已清除。', tone: KToastTone.success);
      case EventView_RecentSaveFailed() ||
          EventView_Save(event: SaveEventView_RecentSaveFailed()):
        KStatusToast.show(context, '最近记录未能保存。', tone: KToastTone.error);
      case EventView_Unlocked() ||
          EventView_Save() ||
          EventView_AttachmentPicker() ||
          EventView_QuickUnlockEnabled() ||
          EventView_QuickUnlockEnableFailed() ||
          EventView_QuickUnlockDisabled() ||
          EventView_QuickUnlockFailed():
        break;
    }
  }

  Future<void> _settings() async {
    if (usesDesktopWindows(Theme.of(context).platform)) {
      try {
        // TODO: 接入 Windows 和 Linux Runner 的原生窗口端口。
        await widget.platform.openWindow(
          'settingsMain',
          'settings',
          title: '设置',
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

  Future<void> _create(String name, String master, bool generateKeyFile) async {
    setState(() {
      _creatingBusy = true;
      _createError = null;
    });
    try {
      await widget.host.run(
        createVault(
          name: name,
          master: master,
          generateKeyFile: generateKeyFile,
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
        onEditMenuChanged: _hasNativeEditMenu ? _queueMenuItems : null,
        host: widget.host,
        onLock: () => widget.host.run(lock()),
      );
    } else if (_creating) {
      page = CreateVaultForm(
        busy: _creatingBusy,
        error: _createError,
        onSubmit: _create,
        onCancel: () => setState(() => _creating = false),
      );
    } else {
      page = UnlockPage(
        key: _unlockForm,
        view: _view,
        onIntent: (intent) => widget.host.run(submitAccess(intent: intent)),
        onCreate: () => setState(() {
          _creating = true;
          _createError = null;
        }),
      );
    }
    final showTouchSettings = ui.touch && !_creating && !unlocked;
    final chrome = KWindowChrome.directionalPaddingOf(context);
    final Widget content;
    if (showTouchSettings) {
      content = Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Align(
            alignment: AlignmentDirectional.topEnd,
            child: Padding(
              padding: EdgeInsetsDirectional.fromSTEB(
                KSpace.sm + chrome.start,
                KSpace.sm + chrome.top,
                KSpace.sm + chrome.end,
                KSpace.sm,
              ),
              child: KIconAction(
                key: const Key('app-settings'),
                label: '设置',
                glyph: Glyph.settings,
                onPressed: _settings,
              ),
            ),
          ),
          Expanded(child: KWindowChrome.consume(top: true, child: page)),
        ],
      );
    } else {
      content = page;
    }
    final scaffold = KWindowChrome.systemOverlay(
      brightness: Theme.of(context).brightness,
      child: Scaffold(
        body: unlocked
            ? KAmbientCanvas.workspace(child: content)
            : KAmbientCanvas(child: content),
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
