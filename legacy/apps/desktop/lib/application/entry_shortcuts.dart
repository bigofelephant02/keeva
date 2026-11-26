import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

import '../secure_input.dart';
import 'action_registry.dart';

/// A disabled entry shortcut is not a match, so text editing and button
/// activation keep their normal key handling even during a focus transition.
class EntrySelectionActivator extends ShortcutActivator {
  EntrySelectionActivator(
    LogicalKeyboardKey key, {
    bool meta = false,
    bool control = false,
    bool shift = false,
    required this.enabled,
  }) : delegate = SingleActivator(
         key,
         meta: meta,
         control: control,
         shift: shift,
       );
  final SingleActivator delegate;
  final bool Function() enabled;
  @override
  Iterable<LogicalKeyboardKey> get triggers => delegate.triggers;
  @override
  String debugDescribeKeys() => delegate.debugDescribeKeys();
  @override
  bool accepts(KeyEvent event, HardwareKeyboard state) =>
      enabled() && delegate.accepts(event, state);
}

/// Command meanings are shared; the host chooses the conventional modifier.
Map<ShortcutActivator, VoidCallback> workspaceShortcutBindings(
  ActionRegistry commands, {
  required bool useMeta,
  bool lockOnly = false,
}) {
  const bindings = [
    (LogicalKeyboardKey.keyF, false, AppCommand.find),
    (LogicalKeyboardKey.comma, false, AppCommand.settings),
    (LogicalKeyboardKey.keyO, false, AppCommand.open),
    (LogicalKeyboardKey.keyL, false, AppCommand.lock),
    (LogicalKeyboardKey.keyN, false, AppCommand.newEntry),
    (LogicalKeyboardKey.keyN, true, AppCommand.newVault),
    (LogicalKeyboardKey.keyS, false, AppCommand.save),
    (LogicalKeyboardKey.keyZ, false, AppCommand.undo),
    (LogicalKeyboardKey.keyZ, true, AppCommand.redo),
  ];
  return {
    for (final (key, shift, command) in bindings)
      if (!lockOnly || command == AppCommand.lock)
        EntrySelectionActivator(
          key,
          shift: shift,
          meta: useMeta,
          control: !useMeta,
          enabled: () => commands.isEnabled(command),
        ): () =>
            unawaited(commands.invoke(command)),
    if (!lockOnly) ...{
      for (final key in [
        LogicalKeyboardKey.enter,
        LogicalKeyboardKey.numpadEnter,
      ])
        EntrySelectionActivator(
          key,
          enabled: () => commands.isEnabled(AppCommand.entryEditSelection),
        ): () =>
            unawaited(commands.invoke(AppCommand.entryEditSelection)),
      EntrySelectionActivator(
        LogicalKeyboardKey.backspace,
        meta: useMeta,
        control: !useMeta,
        enabled: () => commands.isEnabled(AppCommand.recycleSelection),
      ): () =>
          unawaited(commands.invoke(AppCommand.recycleSelection)),
    },
  };
}

/// Shared keyboard scope for locked and unlocked vault pages.
class VaultPageShortcuts extends StatelessWidget {
  const VaultPageShortcuts({
    super.key,
    required this.commands,
    required this.useMeta,
    required this.child,
    this.moveEntries,
    this.dismiss,
    this.lockOnly = false,
    this.focusNode,
  });

  final ActionRegistry commands;
  final bool useMeta;
  final Widget child;
  final bool lockOnly;
  final FocusNode? focusNode;
  final ({bool Function() enabled, ValueChanged<int> move})? moveEntries;
  final ({bool Function() enabled, VoidCallback run})? dismiss;

  @override
  Widget build(BuildContext context) {
    final navigation = moveEntries;
    final cancel = dismiss;
    return CallbackShortcuts(
      bindings: {
        ...workspaceShortcutBindings(
          commands,
          useMeta: useMeta,
          lockOnly: lockOnly,
        ),
        if (!lockOnly && navigation != null)
          ...workspaceEntryNavigationBindings(
            enabled: navigation.enabled,
            move: navigation.move,
          ),
        if (!lockOnly && cancel != null)
          EntrySelectionActivator(
            LogicalKeyboardKey.escape,
            enabled: cancel.enabled,
          ): cancel.run,
      },
      child: Focus(focusNode: focusNode, autofocus: !lockOnly, child: child),
    );
  }
}

/// Routes Escape and system back to the same mounted workspace action.
class VaultBackAction extends StatelessWidget {
  const VaultBackAction({super.key, required this.onBack, required this.child});

  final VoidCallback? onBack;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final back = onBack;
    return CallbackShortcuts(
      bindings: {
        if (back != null)
          const SingleActivator(LogicalKeyboardKey.escape): back,
      },
      child: PopScope(
        canPop: back == null,
        onPopInvokedWithResult: (didPop, _) {
          if (!didPop) back?.call();
        },
        child: child,
      ),
    );
  }
}

bool workspaceEntrySelectionHasFocus({
  required FocusNode search,
  required FocusNode entries,
  required FocusNode inspector,
  required bool activation,
}) {
  if (search.hasFocus || !_workspaceFocusAllowsNavigation()) return false;
  return activation
      ? entries.hasPrimaryFocus || inspector.hasPrimaryFocus
      : entries.hasFocus || inspector.hasFocus;
}

bool _workspaceFocusAllowsNavigation() {
  final focus = FocusManager.instance.primaryFocus?.context;
  try {
    return focus == null ||
        (focus.mounted &&
            focus.widget is! EditableText &&
            focus.findAncestorStateOfType<EditableTextState>() == null &&
            !protectedInputHasFocus(focus));
  } on FlutterError {
    return false;
  }
}

/// Arrow navigation is shared by both workspace hosts. The search field has
/// its own intentional result-navigation handlers and retains native focus.
Map<ShortcutActivator, VoidCallback> workspaceEntryNavigationBindings({
  required bool Function() enabled,
  required ValueChanged<int> move,
}) {
  bool canMove() => enabled() && _workspaceFocusAllowsNavigation();

  return {
    for (final (key, delta) in [
      (LogicalKeyboardKey.arrowDown, 1),
      (LogicalKeyboardKey.arrowUp, -1),
    ])
      EntrySelectionActivator(key, enabled: canMove): () => move(delta),
  };
}
