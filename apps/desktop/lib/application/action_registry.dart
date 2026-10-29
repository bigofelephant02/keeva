import 'dart:async';

/// UI commands share dispatch and current availability across native and Flutter
/// entry points. Business state and mutation validation remain in Rust.
enum AppCommand {
  find,
  newEntry,
  save,
  open,
  newVault,
  saveAs,
  settings,
  lock,
  toggleSidebar,
  editEntry,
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

class ActionRegistry {
  ActionRegistry(this.bindings);
  final Map<AppCommand, CommandBinding> bindings;

  bool isEnabled(AppCommand command) => bindings[command]?.enabled() ?? false;

  Future<void> invoke(AppCommand command) async {
    final binding = bindings[command];
    if (binding != null && binding.enabled()) await binding.execute();
  }
}
