import 'dart:async';

import 'package:flutter/foundation.dart'
    show debugPrint, defaultTargetPlatform, mapEquals;
import 'package:flutter/services.dart'
    show
        HardwareKeyboard,
        KeyEvent,
        LogicalKeyboardKey,
        MissingPluginException,
        PlatformException,
        UndoDirection,
        UndoManager;
import 'package:material_ui/material_ui.dart';

import '../host/effect_host.dart';
import '../platform/platform_channel.dart';
import '../src/rust/api/menu.dart';
import '../theme/theme.dart';
import '../ui/ui.dart';

String? menuCommandActionId(MenuItemActionView command) => switch (command) {
  MenuItemActionView.generator => 'generator',
  MenuItemActionView.appSettings => 'appSettings',
  MenuItemActionView.newVault => 'newVault',
  MenuItemActionView.openVault => 'openVault',
  MenuItemActionView.closeWindow => 'closeWindow',
  MenuItemActionView.newEntry => 'newEntry',
  MenuItemActionView.editEntry => 'editEntry',
  MenuItemActionView.recycleEntry => 'recycleEntry',
  MenuItemActionView.save => 'save',
  MenuItemActionView.vaultSettings => 'vaultSettings',
  MenuItemActionView.importVault => 'importVault',
  MenuItemActionView.exportVault => 'exportVault',
  MenuItemActionView.search => 'search',
  MenuItemActionView.toggleSidebar => 'toggleSidebar',
  MenuItemActionView.undo => 'undo',
  MenuItemActionView.redo => 'redo',
  MenuItemActionView.openMain ||
  MenuItemActionView.lock ||
  MenuItemActionView.quit ||
  MenuItemActionView.cut ||
  MenuItemActionView.copy ||
  MenuItemActionView.paste ||
  MenuItemActionView.delete ||
  MenuItemActionView.selectAll => null,
};

MenuItemActionView? menuCommandForActionId(String action) => switch (action) {
  'openMain' => MenuItemActionView.openMain,
  'generator' => MenuItemActionView.generator,
  'lock' => MenuItemActionView.lock,
  'appSettings' => MenuItemActionView.appSettings,
  'quit' => MenuItemActionView.quit,
  'newVault' => MenuItemActionView.newVault,
  'openVault' => MenuItemActionView.openVault,
  'closeWindow' => MenuItemActionView.closeWindow,
  'newEntry' => MenuItemActionView.newEntry,
  'editEntry' => MenuItemActionView.editEntry,
  'recycleEntry' => MenuItemActionView.recycleEntry,
  'save' => MenuItemActionView.save,
  'vaultSettings' => MenuItemActionView.vaultSettings,
  'importVault' => MenuItemActionView.importVault,
  'exportVault' => MenuItemActionView.exportVault,
  'search' => MenuItemActionView.search,
  'toggleSidebar' => MenuItemActionView.toggleSidebar,
  'undo' => MenuItemActionView.undo,
  'redo' => MenuItemActionView.redo,
  _ => null,
};

class NativeMenuContext {
  const NativeMenuContext({
    required this.window,
    this.session,
    this.entry,
    this.group,
    this.modal = false,
    this.busy = false,
    this.inRecycle = false,
    this.unsubmitted = false,
  });
  final String window;
  final String? session, entry, group;
  final bool modal, busy, inRecycle, unsubmitted;
}

class _HistoryActivator extends SingleActivator {
  const _HistoryActivator(super.trigger, {super.shift = false})
    : super(control: true);

  @override
  bool accepts(KeyEvent event, HardwareKeyboard state) =>
      super.accepts(event, state) &&
      FocusManager.instance.primaryFocus?.context
              ?.findAncestorStateOfType<EditableTextState>() ==
          null;
}

const _desktopShortcuts = <SingleActivator, MenuItemActionView>{
  SingleActivator(LogicalKeyboardKey.comma, control: true):
      MenuItemActionView.appSettings,
  SingleActivator(LogicalKeyboardKey.keyN, control: true, shift: true):
      MenuItemActionView.newVault,
  SingleActivator(LogicalKeyboardKey.keyO, control: true):
      MenuItemActionView.openVault,
  SingleActivator(LogicalKeyboardKey.keyW, control: true):
      MenuItemActionView.closeWindow,
  SingleActivator(LogicalKeyboardKey.keyQ, control: true):
      MenuItemActionView.quit,
  SingleActivator(LogicalKeyboardKey.keyL, control: true):
      MenuItemActionView.lock,
  SingleActivator(LogicalKeyboardKey.keyN, control: true):
      MenuItemActionView.newEntry,
  SingleActivator(LogicalKeyboardKey.keyE, control: true):
      MenuItemActionView.editEntry,
  SingleActivator(LogicalKeyboardKey.keyS, control: true):
      MenuItemActionView.save,
  SingleActivator(LogicalKeyboardKey.keyF, control: true):
      MenuItemActionView.search,
  SingleActivator(LogicalKeyboardKey.keyS, control: true, alt: true):
      MenuItemActionView.toggleSidebar,
  _HistoryActivator(LogicalKeyboardKey.backspace):
      MenuItemActionView.recycleEntry,
  _HistoryActivator(LogicalKeyboardKey.keyZ): MenuItemActionView.undo,
  _HistoryActivator(LogicalKeyboardKey.keyZ, shift: true):
      MenuItemActionView.redo,
  _HistoryActivator(LogicalKeyboardKey.keyY): MenuItemActionView.redo,
};

class NativeMenuHost extends StatefulWidget {
  const NativeMenuHost({
    super.key,
    required this.host,
    required this.platform,
    required this.contextForMenu,
    this.onAction,
    this.onCommand,
    required this.child,
  }) : assert(onAction != null || onCommand != null);
  final EffectHost host;
  final PlatformChannel platform;
  final NativeMenuContext Function() contextForMenu;
  final Future<void> Function(String action)? onAction;
  final Future<void> Function(MenuItemActionView command)? onCommand;
  final Widget child;

  /// Descendant controls defer app commands to this desktop command host.
  static bool handlesShortcutsOf(BuildContext context) =>
      context.findAncestorStateOfType<NativeMenuHostState>()?._desktop == true;

  @override
  State<NativeMenuHost> createState() => NativeMenuHostState();
}

class NativeMenuHostState extends State<NativeMenuHost> {
  StreamSubscription<String>? _commands;
  EditableTextState? _field;
  TextEditingController? _controller;
  var _focusSerial = 0;
  var _queued = false;
  (bool, bool)? _textKey;
  Map<String, bool>? _published;
  Map<String, String>? _publishedReferences;
  Map<String, bool>? _publishedVisibility;
  bool? _isCurrentRoute;
  DateTime? _lastMenuFailureToast;
  int _publishGeneration = 0;
  bool get _desktop => usesDesktopWindows(defaultTargetPlatform);
  bool get _hasMenuBar => hasSystemMenuBar(defaultTargetPlatform);

  @override
  void initState() {
    super.initState();
    if (!_desktop) return;
    _commands = widget.platform.menuSelections().listen(_onCommand);
    FocusManager.instance.addListener(queueRefresh);
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (!_desktop) return;
    final isCurrent = ModalRoute.isCurrentOf(context) == true;
    if (_isCurrentRoute != isCurrent) {
      _isCurrentRoute = isCurrent;
      queueRefresh();
    }
  }

  @override
  void didUpdateWidget(NativeMenuHost oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (!_desktop) return;
    if (oldWidget.platform != widget.platform) {
      _commands?.cancel();
      _commands = widget.platform.menuSelections().listen(_onCommand);
    }
    queueRefresh();
  }

  void _readFocus() {
    final focusContext = FocusManager.instance.primaryFocus?.context;
    final field = focusContext != null && focusContext.mounted
        ? focusContext.findAncestorStateOfType<EditableTextState>()
        : null;
    if (!identical(_field, field) ||
        !identical(_controller, field?.widget.controller)) {
      _controller?.removeListener(_textChanged);
      _field = field;
      _controller = field?.widget.controller;
      _controller?.addListener(_textChanged);
      _focusSerial++;
      _textKey = null;
    }
  }

  void _textChanged() {
    // Only menu-relevant text state republishes the menu.
    final value = _controller?.value;
    final key = value == null
        ? null
        : (
            value.selection.isValid && !value.selection.isCollapsed,
            value.text.isNotEmpty,
          );
    if (key == _textKey) return;
    _textKey = key;
    queueRefresh();
  }

  MenuContextView _context() {
    _readFocus();
    final view = widget.contextForMenu();
    final field = _field;
    final actions = <String>[];
    if (field != null) {
      final input = field.widget;
      final value = input.controller.value;
      final selection = value.selection.isValid && !value.selection.isCollapsed;
      if (!input.readOnly) {
        final history = UndoManager.client;
        if (history?.canUndo == true) actions.add('undo');
        if (history?.canRedo == true) actions.add('redo');
        actions.add('paste');
        if (selection) actions.add('delete');
      }
      if (selection && input.enableInteractiveSelection && !input.obscureText) {
        if (field.copyEnabled) actions.add('copy');
        if (field.cutEnabled) actions.add('cut');
      }
      if (input.enableInteractiveSelection &&
          value.text.isNotEmpty &&
          !(input.readOnly && input.obscureText)) {
        actions.add('selectAll');
      }
    }
    return MenuContextView(
      window: view.window,
      session: view.session,
      entry: view.entry,
      group: view.group,
      busy: view.busy,
      inRecycle: view.inRecycle,
      unsubmitted: view.unsubmitted,
      modal: view.modal || ModalRoute.of(context)?.isCurrent == false,
      focus: field == null ? null : 'field-$_focusSerial',
      textActions: actions,
    );
  }

  void queueRefresh() {
    if (!mounted || _queued || !_desktop) return;
    _queued = true;
    // Hidden desktop windows receive menu commands without rendering frames.
    scheduleMicrotask(() {
      _queued = false;
      if (mounted) unawaited(_publish());
    });
  }

  void _reportMenuFailure(Type errorType) {
    debugPrint('NativeMenuHost menu failure: $errorType');
    if (!mounted) return;
    final now = DateTime.now();
    final last = _lastMenuFailureToast;
    if (last != null && now.difference(last) < KDurations.errorToast) return;
    final overlay = Overlay.maybeOf(context, rootOverlay: true);
    if (overlay != null && overlay.mounted) {
      _lastMenuFailureToast = now;
      KStatusToast.showIn(overlay, '无法更新应用菜单', tone: KToastTone.error);
    }
  }

  Future<void> _publish() async {
    if (!mounted || !_desktop) return;
    final generation = ++_publishGeneration;
    final snapshot = menuSnapshot(context: _context());
    final enabled = {for (final item in snapshot.items) item.id: item.enabled};
    final references = {
      for (final item in snapshot.items) item.id: item.reference,
    };
    final visibility = {
      for (final item in snapshot.items) item.id: item.visible,
    };
    final unchanged =
        mapEquals(_published, enabled) &&
        mapEquals(_publishedReferences, references) &&
        mapEquals(_publishedVisibility, visibility);
    _published = enabled;
    _publishedReferences = references;
    _publishedVisibility = visibility;
    final publish = !_hasMenuBar || unchanged
        ? Future<void>.value()
        : widget.platform.setMenuItems(
            enabled,
            references: references,
            visibility: visibility,
          );
    try {
      await Future.wait([publish, widget.host.run(snapshot.result)]);
      if (generation == _publishGeneration) _lastMenuFailureToast = null;
    } on MissingPluginException {
      // A widget test may have no native menu host.
    } on PlatformException catch (error) {
      _clearPublished();
      _reportMenuFailure(error.runtimeType);
    } on Exception catch (error) {
      _clearPublished();
      _reportMenuFailure(error.runtimeType);
    }
  }

  void _clearPublished() {
    _published = null;
    _publishedReferences = null;
    _publishedVisibility = null;
  }

  Future<void> _triggerShortcut(MenuItemActionView command) async {
    if (!mounted) return;
    final menuContext = _context();
    try {
      final snapshot = menuSnapshot(context: menuContext);
      await widget.host.run(snapshot.result);
      if (!mounted) return;
      for (final item in snapshot.items) {
        if (item.action == command) {
          await _onCommand(item.reference);
          return;
        }
      }
    } on MissingPluginException {
      // A widget test may have no native menu host.
    } on PlatformException catch (error) {
      _reportMenuFailure(error.runtimeType);
    } on Exception catch (error) {
      _reportMenuFailure(error.runtimeType);
    }
  }

  Future<void> _onCommand(String reference) async {
    if (!mounted) return;
    if (reference == 'menuOpened') {
      await _publish();
      return;
    }
    try {
      final result = menuExecute(reference: reference, context: _context());
      final commandResult = result.result;
      if (commandResult.events.isNotEmpty || commandResult.changed) {
        await widget.host.run(commandResult);
      }
      if (!mounted) return;
      await _dispatchMenuResult(result);
    } on MissingPluginException {
      // A widget test may have no native menu host.
    } on PlatformException catch (error) {
      _reportMenuFailure(error.runtimeType);
    } on Exception catch (error) {
      _reportMenuFailure(error.runtimeType);
    }
  }

  Future<void> _dispatchMenuResult(MenuResultView result) async {
    final action = result.action;
    if (action != null && action.startsWith('text')) {
      await _textAction(action);
      queueRefresh();
      return;
    }
    final command =
        result.command ??
        (action == null ? null : menuCommandForActionId(action));
    if (command != null) {
      if (command == MenuItemActionView.openMain ||
          command == MenuItemActionView.lock ||
          command == MenuItemActionView.quit) {
        await _publish();
        return;
      }
      if (widget.onCommand case final onCommand?) {
        await onCommand(command);
      } else if (menuCommandActionId(command) case final actionId?) {
        await widget.onAction?.call(actionId);
      } else {
        await _publish();
        return;
      }
      queueRefresh();
      return;
    }
    if (action == null) {
      await _publish();
      return;
    }
    await widget.onAction?.call(action);
    queueRefresh();
  }

  Future<void> _textAction(String action) async {
    final field = _field;
    if (field == null || !field.mounted) return;
    const cause = SelectionChangedCause.keyboard;
    switch (action) {
      case 'textUndo':
        UndoManager.client?.handlePlatformUndo(UndoDirection.undo);
      case 'textRedo':
        UndoManager.client?.handlePlatformUndo(UndoDirection.redo);
      case 'textCut':
        field.cutSelection(cause);
      case 'textCopy':
        field.copySelection(cause);
      case 'textPaste':
        await field.pasteText(cause);
      case 'textSelectAll':
        field.selectAll(cause);
      case 'textDelete':
        final value = field.textEditingValue;
        if (value.selection.isValid && !value.selection.isCollapsed) {
          field.userUpdateTextEditingValue(
            value.replaced(value.selection, ''),
            cause,
          );
        }
    }
  }

  @override
  void dispose() {
    _commands?.cancel();
    FocusManager.instance.removeListener(queueRefresh);
    _controller?.removeListener(_textChanged);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!_desktop) return widget.child;
    return NotificationListener<KTextHistoryChanged>(
      onNotification: (_) {
        queueRefresh();
        return false;
      },
      child: _hasMenuBar
          ? widget.child
          : CallbackShortcuts(
              bindings: {
                for (final shortcut in _desktopShortcuts.entries)
                  shortcut.key: () =>
                      unawaited(_triggerShortcut(shortcut.value)),
              },
              child: Shortcuts(
                shortcuts: const {
                  SingleActivator(LogicalKeyboardKey.keyY, control: true):
                      RedoTextIntent(SelectionChangedCause.keyboard),
                },
                child: widget.child,
              ),
            ),
    );
  }
}
