import 'dart:async';

/// UI commands share dispatch and current availability across native and Flutter
/// entry points. Business state and mutation validation remain in Rust.
enum AppCommand {
  undo,
  redo,
  undoDraft,
  redoDraft,
  find,
  newEntry,
  save,
  open,
  openRecent,
  newVault,
  saveAs,
  manualBackup,
  backupList,
  settings,
  vaultSettings,
  lock,
  toggleSidebar,
  editEntry,
  entryEditSelection,
  recycleSelection,
  favoriteEntry,
  moveEntry,
  trashEntry,
  restoreEntry,
  deleteEntry,
  attachments,
  history,
  batchMove,
  batchCopy,
  batchTags,
  batchFavorite,
  batchUnfavorite,
  batchTrash,
  batchRestore,
}

class CommandBinding {
  const CommandBinding({required this.enabled, required this.execute});
  final bool Function() enabled;
  final FutureOr<void> Function() execute;
}

/// Identity keys keep arguments typed without coupling dispatch to Widgets.
class ArgumentCommand<T> {
  const ArgumentCommand(this.name);
  final String name;
}

class ArgumentBinding<T> {
  const ArgumentBinding({required this.enabled, required this.execute});
  final bool Function(T) enabled;
  final FutureOr<void> Function(T) execute;
}

class GroupEditorRequest {
  const GroupEditorRequest({this.id, this.parent});
  final String? id, parent;
}

const groupEditorCommand = ArgumentCommand<GroupEditorRequest>('groupEditor');

enum GroupOperation { move, trash, restore, delete, emptyRecycleBin }

class GroupOperationRequest {
  const GroupOperationRequest(this.id, this.operation);
  final String id;
  final GroupOperation operation;

  bool allowsTarget({
    required bool root,
    required bool recycleBin,
    required bool recycled,
  }) {
    if (operation == GroupOperation.emptyRecycleBin) return recycleBin;
    if (root || recycleBin) return false;
    return switch (operation) {
      GroupOperation.move || GroupOperation.trash => !recycled,
      GroupOperation.restore || GroupOperation.delete => recycled,
      GroupOperation.emptyRecycleBin => false,
    };
  }
}

const groupOperationCommand = ArgumentCommand<GroupOperationRequest>(
  'groupOperation',
);

class ActionRegistry {
  ActionRegistry(this.bindings);
  final Map<AppCommand, CommandBinding> bindings;

  final Map<Object, bool Function(Object?)> _argumentAvailability = {};
  final Map<Object, Future<void> Function(Object?)> _argumentExecutors = {};

  void registerArgument<T>(
    ArgumentCommand<T> command,
    ArgumentBinding<T> binding,
  ) {
    _argumentAvailability[command] = (value) => binding.enabled(value as T);
    _argumentExecutors[command] = (value) async => binding.execute(value as T);
  }

  bool isArgumentEnabled<T>(ArgumentCommand<T> command, T argument) =>
      _argumentAvailability[command]?.call(argument) ?? false;

  Future<void> invokeArgument<T>(ArgumentCommand<T> command, T argument) async {
    if (isArgumentEnabled(command, argument)) {
      await _argumentExecutors[command]?.call(argument);
    }
  }

  bool isEnabled(AppCommand command) => bindings[command]?.enabled() ?? false;

  Future<void> invoke(AppCommand command) async {
    final binding = bindings[command];
    if (binding != null && binding.enabled()) await binding.execute();
  }
}
