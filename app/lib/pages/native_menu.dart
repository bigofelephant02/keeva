import 'dart:async';

import 'package:flutter/foundation.dart' show defaultTargetPlatform;
import 'package:flutter/services.dart'
    show MissingPluginException, UndoDirection, UndoManager;
import 'package:material_ui/material_ui.dart';

import '../host/effect_host.dart';
import '../platform/platform_channel.dart';
import '../src/rust/api/menu.dart';
import '../ui/ui.dart';

/// Window, selection and unsubmitted input belong to the foreground UI.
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

class NativeMenuHost extends StatefulWidget {
  const NativeMenuHost({
    super.key,
    required this.host,
    required this.platform,
    required this.contextForMenu,
    required this.onAction,
    required this.child,
  });
  final EffectHost host;
  final PlatformChannel platform;
  final NativeMenuContext Function() contextForMenu;
  final Future<void> Function(String action) onAction;
  final Widget child;

  @override
  State<NativeMenuHost> createState() => NativeMenuHostState();
}

class NativeMenuHostState extends State<NativeMenuHost> {
  StreamSubscription<String>? _commands;
  EditableTextState? _field;
  TextEditingController? _controller;
  var _focusSerial = 0;
  var _queued = false;
  bool get _native => defaultTargetPlatform == TargetPlatform.macOS;

  @override
  void initState() {
    super.initState();
    if (!_native) return;
    _commands = widget.platform.menuSelections().listen(_onCommand);
    FocusManager.instance.addListener(queueRefresh);
  }

  void _readFocus() {
    final field = FocusManager.instance.primaryFocus?.context
        ?.findAncestorStateOfType<EditableTextState>();
    if (!identical(_field, field) ||
        !identical(_controller, field?.widget.controller)) {
      _controller?.removeListener(_textChanged);
      _field = field;
      _controller = field?.widget.controller;
      _controller?.addListener(_textChanged);
      _focusSerial++;
    }
  }

  void _textChanged() {
    // Selection and contents can change while a native menu is open.
    _focusSerial++;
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
    if (!mounted || _queued || !_native) return;
    _queued = true;
    // A hidden macOS window receives menu commands without rendering frames.
    scheduleMicrotask(() {
      _queued = false;
      if (mounted) unawaited(_publish());
    });
  }

  Future<void> _publish() async {
    if (!mounted || !_native) return;
    final snapshot = menuSnapshot(context: _context());
    final publish = widget.platform.setMenuItems(
      {for (final item in snapshot.items) item.id: item.enabled},
      references: {for (final item in snapshot.items) item.id: item.reference},
    );
    try {
      await Future.wait([publish, widget.host.run(snapshot.reply)]);
    } on MissingPluginException {
      // A widget test may have no native menu host.
    }
  }

  Future<void> _onCommand(String reference) async {
    if (!mounted) return;
    if (reference == 'menuOpened') {
      await _publish();
      return;
    }
    final result = menuExecute(reference: reference, context: _context());
    final action = result.action;
    final reply = result.reply;
    if (reply.effects.isNotEmpty || reply.events.isNotEmpty || reply.changed) {
      await widget.host.run(reply);
    }
    if (!mounted) return;
    if (action == null) {
      await _publish();
      return;
    }
    if (action.startsWith('text')) {
      await _textAction(action);
    } else {
      await widget.onAction(action);
    }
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
        field.userUpdateTextEditingValue(
          value.replaced(value.selection, ''),
          cause,
        );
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
    if (!_native) return widget.child;
    ModalRoute.isCurrentOf(context);
    queueRefresh();
    return NotificationListener<KTextHistoryChanged>(
      onNotification: (_) {
        queueRefresh();
        return false;
      },
      child: widget.child,
    );
  }
}
