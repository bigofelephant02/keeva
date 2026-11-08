import '../bridge/editing_state.dart';
import 'action_registry.dart';

/// Translates system menu gestures into the same commands as Flutter controls.
class WorkspaceNativeCommands {
  const WorkspaceNativeCommands(this.registry);

  final ActionRegistry registry;

  static const _commands = <String, AppCommand>{
    'helpRequested': AppCommand.help,
    'recoveryRequested': AppCommand.recoveries,
    'undoRequested': AppCommand.undo,
    'redoRequested': AppCommand.redo,
    'findRequested': AppCommand.find,
    'newEntryRequested': AppCommand.newEntry,
    'saveRequested': AppCommand.save,
    'openRequested': AppCommand.open,
    'openRecentRequested': AppCommand.openRecent,
    'newRequested': AppCommand.newVault,
    'saveAsRequested': AppCommand.saveAs,
    'settingsRequested': AppCommand.settings,
    'vaultSettingsRequested': AppCommand.vaultSettings,
    'toggleSidebarRequested': AppCommand.toggleSidebar,
    'lockRequested': AppCommand.lock,
    'closeVaultRequested': AppCommand.closeVault,
    'manualBackupRequested': AppCommand.manualBackup,
    'backupListRequested': AppCommand.backupList,
  };
  Map<String, bool> availability() => {
    for (final entry in _commands.entries)
      entry.key: registry.isEnabled(entry.value),
  };

  AppCommand? resolve(
    String event,
    Object? arguments, {
    required String? selection,
    required BridgeUnlockState? session,
    required int entryStamp,
    required bool textUndoFocused,
  }) {
    final command = switch (event) {
      'entryEditRequested' => AppCommand.entryEditSelection,
      'recycleSelectionRequested' => AppCommand.recycleSelection,
      _ => _commands[event],
    };
    if (command == null) return null;
    final selectionAction = command == AppCommand.entryEditSelection ||
        command == AppCommand.recycleSelection;
    final undoAction = command == AppCommand.undo || command == AppCommand.redo;
    const scoped = {
      AppCommand.find,
      AppCommand.newEntry,
      AppCommand.save,
      AppCommand.saveAs,
      AppCommand.vaultSettings,
      AppCommand.toggleSidebar,
      AppCommand.closeVault,
      AppCommand.manualBackup,
      AppCommand.backupList,
    };
    if (selectionAction || undoAction || scoped.contains(command)) {
      if (arguments is! Map ||
          arguments['selection'] != selection ||
          arguments['handle'] != session?.handle ||
          arguments['epoch'] != session?.epoch) {
        return null;
      }
      if (selectionAction &&
          (session == null || arguments['entryActionStamp'] != entryStamp)) {
        return null;
      }
      if (undoAction && session == null && !textUndoFocused) return null;
    }
    return command;
  }
}
