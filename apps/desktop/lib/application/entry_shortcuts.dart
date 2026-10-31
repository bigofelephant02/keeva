import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// A disabled entry shortcut is not a match, so text editing and button
/// activation keep their normal key handling even during a focus transition.
class EntrySelectionActivator extends ShortcutActivator {
  EntrySelectionActivator(
    LogicalKeyboardKey key, {
    bool meta = false,
    required this.enabled,
  }) : delegate = SingleActivator(key, meta: meta);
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
