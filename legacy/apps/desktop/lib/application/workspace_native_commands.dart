import '../bridge/editing_state.dart';
import '../platform/contracts.dart' show WindowCommandContext;
import 'action_registry.dart';

/// Translates system menu gestures into the same commands as Flutter controls.
class WorkspaceNativeCommands {
  const WorkspaceNativeCommands(this.registry);

  final ActionRegistry registry;

  Set<AppCommand> availability() =>
      AppCommand.values.where(registry.isEnabled).toSet();

  AppCommand? resolve(
    AppCommand command,
    WindowCommandContext? context, {
    required String? selection,
    required BridgeUnlockState? session,
    required int entryStamp,
    required bool textUndoFocused,
  }) {
    if (command == AppCommand.lock) {
      if (context == null || context.selection != selection) return null;
      // The host can receive an authentication result before Flutter publishes it.
      if (session != null &&
          (context.handle != session.handle ||
              context.epoch != session.epoch)) {
        return null;
      }
      return command;
    }
    final selectionAction =
        command == AppCommand.entryEditSelection ||
        command == AppCommand.recycleSelection;
    final undoAction = command == AppCommand.undo || command == AppCommand.redo;
    const scoped = {
      AppCommand.find,
      AppCommand.newEntry,
      AppCommand.vaultSettings,
      AppCommand.toggleSidebar,
    };
    if (selectionAction || undoAction || scoped.contains(command)) {
      if (context == null ||
          context.selection != selection ||
          context.handle != session?.handle ||
          context.epoch != session?.epoch) {
        return null;
      }
      if (selectionAction &&
          (session == null || context.entryActionStamp != entryStamp)) {
        return null;
      }
      if (undoAction && session == null && !textUndoFocused) return null;
    }
    return command;
  }
}
