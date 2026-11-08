import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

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
}) {
  const bindings = [
    (LogicalKeyboardKey.keyF, false, AppCommand.find),
    (LogicalKeyboardKey.comma, false, AppCommand.settings),
    (LogicalKeyboardKey.keyO, false, AppCommand.open),
    (LogicalKeyboardKey.keyL, false, AppCommand.lock),
    (LogicalKeyboardKey.keyN, false, AppCommand.newEntry),
    (LogicalKeyboardKey.keyN, true, AppCommand.newVault),
    (LogicalKeyboardKey.keyS, false, AppCommand.save),
    (LogicalKeyboardKey.keyS, true, AppCommand.saveAs),
    (LogicalKeyboardKey.keyZ, false, AppCommand.undo),
    (LogicalKeyboardKey.keyZ, true, AppCommand.redo),
  ];
  return {
    for (final (key, shift, command) in bindings)
      EntrySelectionActivator(
        key,
        shift: shift,
        meta: useMeta,
        control: !useMeta,
        enabled: () => commands.isEnabled(command),
      ): () =>
          unawaited(commands.invoke(command)),
  };
}
