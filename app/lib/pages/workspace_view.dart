import 'dart:async';

import 'package:flutter/services.dart'
    show HardwareKeyboard, KeyDownEvent, KeyEvent, LogicalKeyboardKey;
import 'package:material_ui/material_ui.dart';

import '../host/effect_host.dart';
import '../src/rust/api/access.dart';
import '../theme/theme.dart';
import '../ui/ui.dart';
import 'access_feedback.dart';
import 'native_menu.dart';
import 'shared/entry_visuals.dart';
import 'shared/workspace_menu_port.dart';
import 'workspace_controller.dart';
import 'workspace_draft_editor.dart';
import 'workspace_reader_media.dart';
import 'workspace_structure.dart';
import 'workspace_text_layout.dart';
import 'workspace_view_overlays.dart';
import 'workspace_view_panes.dart';

class Workspace extends StatefulWidget {
  const Workspace({
    super.key,
    required this.host,
    required this.onLock,
    this.target,
    this.onSettings,
    this.onEditMenuChanged,
  });

  final EffectHost host;
  final VoidCallback onLock;
  final VaultSummary? target;
  final VoidCallback? onSettings;
  final VoidCallback? onEditMenuChanged;

  @override
  State<Workspace> createState() => WorkspaceState();
}

class WorkspaceState extends State<Workspace> implements WorkspaceMenuPort {
  final _scaffold = GlobalKey<ScaffoldState>();
  final _historyPanelKey = GlobalKey<WorkspaceHistoryPanelState>();
  final _structureKey = GlobalKey<WorkspaceStructureTaskState>();
  final _editorKey = GlobalKey<WorkspaceDraftEditorState>();
  final _lockConfirm = KConfirmationController();
  late final WorkspaceController _controller;
  bool _editMenuQueued = false;

  @override
  bool get suppressesCopyToast => _controller.generatorOpen;

  @override
  bool get hasUnsubmittedInput =>
      _editorKey.currentState?.hasUnsubmittedInput ?? false;

  @override
  bool get isMenuModal => _controller.isMenuModal(
    hasEditorModalPrompt: _editorKey.currentState?.hasModalPrompt == true,
  );

  @override
  bool get isMenuBusy =>
      _controller.undoBusy || (_editorKey.currentState?.isBusy ?? false);

  @override
  String? get activeSession => _controller.activeSession;

  @override
  String? get selectedEntryId => _controller.selected?.id;

  @override
  String? get activeGroupId => _controller.activeGroupId;

  @override
  bool get isInRecycle => _controller.inRecycle;

  @override
  void beginNewEntry() => unawaited(_controller.beginDraft());

  @override
  void editSelectedEntry() {
    if (_controller.selected?.id case final id?) {
      unawaited(_controller.beginDraft(entryId: id));
    }
  }

  @override
  void recycleSelectedEntry() => _controller.recycleSelectedEntry();

  @override
  Future<void> saveActiveDraft() =>
      _editorKey.currentState?.saveDraft() ?? Future.value();

  @override
  void findInEntries() => unawaited(_controller.find());

  @override
  void toggleSidebar() => _controller.toggleSidebar(
    width: MediaQuery.sizeOf(context).width,
    isDrawerOpen: _scaffold.currentState?.isDrawerOpen == true,
  );

  @override
  void runEditHistory({required bool redo}) => _runEditHistory(redo: redo);

  @override
  void initState() {
    super.initState();
    _controller = WorkspaceController(
      host: widget.host,
      onToast: _showToast,
      onActionToast: _showActionToast,
      onEditMenuChanged: widget.onEditMenuChanged,
      onCloseDrawer: () => _scaffold.currentState?.closeDrawer(),
      onOpenDrawer: () => _scaffold.currentState?.openDrawer(),
      onHistorySettingsChanged: () =>
          _historyPanelKey.currentState?.reloadAfterSettingsChange(),
      onConfirmLeaveDraft: () =>
          _editorKey.currentState?.confirmLeave() ?? Future.value(false),
      isDraftDirty: () => _editorKey.currentState?.hasDirtyOrUnaccepted == true,
    )..initialize();
    _controller.addListener(_notifyEditMenuChanged);
    _notifyEditMenuChanged();
  }

  @override
  void didUpdateWidget(Workspace oldWidget) {
    super.didUpdateWidget(oldWidget);
    if ((oldWidget.onEditMenuChanged == null) !=
            (widget.onEditMenuChanged == null) ||
        oldWidget.target != widget.target) {
      _notifyEditMenuChanged();
    }
  }

  void _notifyEditMenuChanged() {
    if (!mounted || widget.onEditMenuChanged == null || _editMenuQueued) return;
    _editMenuQueued = true;
    scheduleMicrotask(() {
      _editMenuQueued = false;
      if (mounted) widget.onEditMenuChanged?.call();
    });
  }

  void _showToast(String message, {bool isError = false, KToastTone? tone}) {
    if (!mounted) return;
    showToast(
      context,
      message,
      tone: tone ?? (isError ? KToastTone.error : KToastTone.success),
    );
  }

  void _showActionToast(
    String message, {
    bool isError = false,
    String? actionLabel,
    VoidCallback? onAction,
  }) {
    if (!mounted) return;
    KStatusToast.show(
      context,
      message,
      tone: isError ? KToastTone.error : KToastTone.success,
      action: actionLabel != null && onAction != null
          ? (label: actionLabel, onPressed: onAction)
          : null,
    );
  }

  KeyEventResult _historyShortcut(FocusNode node, KeyEvent event) {
    final keyboard = HardwareKeyboard.instance;
    if (NativeMenuHost.handlesShortcutsOf(context) ||
        event is! KeyDownEvent ||
        (event.logicalKey != LogicalKeyboardKey.keyZ &&
            event.logicalKey != LogicalKeyboardKey.keyY) ||
        keyboard.isAltPressed ||
        keyboard.isMetaPressed ||
        !keyboard.isControlPressed ||
        (event.logicalKey == LogicalKeyboardKey.keyY &&
            keyboard.isShiftPressed) ||
        focusedEditField != null) {
      return KeyEventResult.ignored;
    }
    return _runEditHistory(
          redo:
              keyboard.isShiftPressed ||
              event.logicalKey == LogicalKeyboardKey.keyY,
        )
        ? KeyEventResult.handled
        : KeyEventResult.ignored;
  }

  ({VoidCallback? undo, VoidCallback? redo})? get _activeDraftHistory =>
      _controller.hasPanel ? null : _editorKey.currentState?.historyActions;

  bool _runEditHistory({required bool redo}) {
    if (_controller.draft != null) {
      final history = _activeDraftHistory;
      (redo ? history?.redo : history?.undo)?.call();
      return true;
    }
    return _controller.runStructureHistory(redo: redo);
  }

  void _closeReaderMedia() {
    if (_historyPanelKey.currentState?.dismissDelete() == true) return;
    _controller.closeReaderMedia();
  }

  void _cancelDraft() => unawaited(_editorKey.currentState?.cancel());

  Future<void> _requestManualLock() async {
    final editor = _editorKey.currentState;
    if (editor != null && editor.isBusy) return;
    if (editor == null || !editor.hasDirtyOrUnaccepted) {
      widget.onLock();
      return;
    }
    final confirmed = await _lockConfirm.ask(
      context,
      title: '锁定密码库？',
      detail: '尚有未保存的修改，锁定后将丢弃',
      cancel: '继续编辑',
      action: '丢弃并锁定',
      danger: true,
    );
    if (confirmed && mounted) widget.onLock();
  }

  @override
  void dispose() {
    _lockConfirm.dispose();
    _controller.removeListener(_notifyEditMenuChanged);
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final width = constraints.maxWidth;
      final compact = width < KBreakpoint.medium;
      final single = width < KBreakpoint.expanded;
      final ui = KUi.of(context);
      final scaffold = buildWorkspaceScaffold(
        context: context,
        scaffoldKey: _scaffold,
        editorKey: _editorKey,
        controller: _controller,
        host: widget.host,
        target: widget.target,
        onLock: () => unawaited(_requestManualLock()),
        onSettings: widget.onSettings,
        onEditMenuChanged: widget.onEditMenuChanged,
        ui: ui,
        width: width,
        compact: compact,
        single: single,
      );
      final workspaceStack = ListenableBuilder(
        listenable: _controller.overlayListenable,
        child: scaffold,
        builder: (context, child) => buildWorkspaceOverlayStack(
          ui: ui,
          controller: _controller,
          host: widget.host,
          compact: compact,
          historyPanelKey: _historyPanelKey,
          structureKey: _structureKey,
          editorKey: _editorKey,
          onCloseReaderMedia: _closeReaderMedia,
          scaffoldChild: child!,
        ),
      );
      final bannerBody = ListenableBuilder(
        listenable: _controller.bannerListenable,
        child: workspaceStack,
        builder: (context, child) => buildWorkspaceBannerColumn(
          context: context,
          controller: _controller,
          workspaceStack: child!,
        ),
      );
      final focusableBody = Focus(
        autofocus: true,
        onKeyEvent: _historyShortcut,
        child: bannerBody,
      );
      return WorkspaceTextLayoutScope(
        cache: _controller.textLayoutCache,
        child: ListenableBuilder(
          listenable: _controller.overlayListenable,
          child: focusableBody,
          builder: (context, child) => buildWorkspaceShortcutsAndPopScope(
            controller: _controller,
            scaffoldKey: _scaffold,
            historyPanelKey: _historyPanelKey,
            structureKey: _structureKey,
            compact: compact,
            single: single,
            menuShortcutsHandled: NativeMenuHost.handlesShortcutsOf(context),
            onCloseReaderMedia: _closeReaderMedia,
            onCancelDraft: _cancelDraft,
            child: child!,
          ),
        ),
      );
    },
  );
}
