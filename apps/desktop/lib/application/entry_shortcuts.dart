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
    required this.enabled,
  }) : delegate = SingleActivator(key, meta: meta, control: control);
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
  final keys = {
    LogicalKeyboardKey.keyF: AppCommand.find,
    LogicalKeyboardKey.comma: AppCommand.settings,
    LogicalKeyboardKey.keyO: AppCommand.open,
    LogicalKeyboardKey.keyL: AppCommand.lock,
  };
  return {
    for (final entry in keys.entries)
      EntrySelectionActivator(
        entry.key,
        meta: useMeta,
        control: !useMeta,
        enabled: () => commands.isEnabled(entry.value),
      ): () => unawaited(commands.invoke(entry.value)),
  };
}
