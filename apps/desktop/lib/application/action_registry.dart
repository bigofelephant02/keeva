import 'dart:async';

/// UI commands share dispatch and current availability across native and Flutter
/// entry points. Business state and mutation validation remain in Rust.
enum AppCommand {
  help,
  recoveries,
  undo,
  redo,
  undoDraft,
  redoDraft,
  find,
  newEntry,
  save,
  open,
  openRecent,
  clearRecent,
  closeVault,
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
  generatePassword,
}

/// `handled` means the existing handler owned presentation; it does not claim
/// that a mutation was accepted or saved. Only a result-bearing handler may
/// explicitly report completion or cancellation.
enum CommandDisposition { handled, completed, cancelled, disabled, failed }

enum CommandFailure { unavailable, operationFailed }

class CommandResult {
  const CommandResult.handled()
    : disposition = CommandDisposition.handled,
      failure = null;
  const CommandResult.completed()
    : disposition = CommandDisposition.completed,
      failure = null;
  const CommandResult.cancelled()
    : disposition = CommandDisposition.cancelled,
      failure = null;
  const CommandResult.disabled()
    : disposition = CommandDisposition.disabled,
      failure = null;
  const CommandResult.failed(CommandFailure failure)
    : disposition = CommandDisposition.failed,
      failure = failure;
  final CommandDisposition disposition;
  // Fixed classification only: no exception, parameters, details or messages.
  final CommandFailure? failure;
}

void _ignoreCommand() {}
void _ignoreArgument(Object? _) {}

class CommandBinding {
  const CommandBinding({required this.enabled, required this.execute})
    : _result = null;
  const CommandBinding.withResult({
    required this.enabled,
    required FutureOr<CommandResult> Function() execute,
  }) : _result = execute,
       execute = _ignoreCommand;
  final bool Function() enabled;
  final FutureOr<void> Function() execute;
  final FutureOr<CommandResult> Function()? _result;
  CommandBinding guardedBy(bool Function() current) => CommandBinding.withResult(
    enabled: () => current() && enabled(),
    execute: _run,
  );

  Future<CommandResult> _run() async {
    final result = _result;
    if (result != null) return await result();
    await execute();
    return const CommandResult.handled();
  }
}

/// Identity keys keep arguments typed without coupling dispatch to Widgets.
class ArgumentCommand<T> {
  const ArgumentCommand(this.name);
  final String name;
}

const selectRecentVaultCommand = ArgumentCommand<String>('selectRecentVault');
const forgetRecentVaultCommand = ArgumentCommand<String>('forgetRecentVault');

class ArgumentBinding<T> {
  const ArgumentBinding({required this.enabled, required this.execute})
    : _result = null;
  const ArgumentBinding.withResult({
    required this.enabled,
    required FutureOr<CommandResult> Function(T) execute,
  }) : _result = execute,
       execute = _ignoreArgument;
  final bool Function(T) enabled;
  final FutureOr<void> Function(T) execute;
  final FutureOr<CommandResult> Function(T)? _result;
  Future<CommandResult> _run(T value) async {
    final result = _result;
    if (result != null) return await result(value);
    await execute(value);
    return const CommandResult.handled();
  }
}

class GroupEditorRequest {
  const GroupEditorRequest({this.id, this.parent});
  final String? id, parent;
}

const groupEditorCommand = ArgumentCommand<GroupEditorRequest>('groupEditor');

enum GroupOperation { move, trash, restore, delete, emptyRecycleBin }

class GroupOperationRequest {
  const GroupOperationRequest(this.id, this.operation, {this.destination});
  final String id;
  final GroupOperation operation;
  final String? destination;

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
  ActionRegistry(
    this.bindings, {
    this.captureContext,
    this.isContextCurrent,
    this.onResult,
  });
  final Map<AppCommand, CommandBinding> bindings;
  // A window supplies an opaque presentation stamp. The Registry neither
  // interprets nor returns it, and never owns a vault/session state machine.
  final Object? Function()? captureContext;
  final bool Function(Object?)? isContextCurrent;
  final void Function(CommandResult)? onResult;
  final Map<Object, bool Function(Object?)> _argumentAvailability = {};
  final Map<Object, Future<CommandResult> Function(Object?)>
  _argumentExecutors = {};

  void registerArgument<T>(
    ArgumentCommand<T> command,
    ArgumentBinding<T> binding,
  ) {
    _argumentAvailability[command] = (value) => binding.enabled(value as T);
    _argumentExecutors[command] = (value) => binding._run(value as T);
  }

  bool isArgumentEnabled<T>(ArgumentCommand<T> command, T argument) {
    try {
      return _argumentAvailability[command]?.call(argument) ?? false;
    } catch (_) {
      return false;
    }
  }

  Future<CommandResult> invokeArgument<T>(
    ArgumentCommand<T> command,
    T argument,
  ) {
    final enabled = _argumentAvailability[command],
        execute = _argumentExecutors[command];
    return _invoke(
      () => enabled != null && execute != null && enabled(argument),
      () => execute!(argument),
    );
  }

  bool isEnabled(AppCommand command) {
    try {
      return bindings[command]?.enabled() ?? false;
    } catch (_) {
      return false;
    }
  }

  void Function()? callback(AppCommand command) =>
      isEnabled(command) ? () => unawaited(invoke(command)) : null;

  Future<CommandResult> invoke(AppCommand command) {
    final binding = bindings[command];
    return _invoke(
      () => binding != null && binding.enabled(),
      () => binding!._run(),
    );
  }

  Future<CommandResult> _invoke(
    bool Function() enabled,
    Future<CommandResult> Function() execute,
  ) async {
    final Object? stamp;
    try {
      stamp = captureContext?.call();
    } catch (_) {
      return const CommandResult.failed(CommandFailure.unavailable);
    }
    CommandResult result;
    try {
      if (!enabled()) return _publish(const CommandResult.disabled(), stamp);
    } catch (_) {
      return _publish(
        const CommandResult.failed(CommandFailure.unavailable),
        stamp,
      );
    }
    try {
      result = await execute();
    } catch (_) {
      result = const CommandResult.failed(CommandFailure.operationFailed);
    }
    return _publish(result, stamp);
  }

  CommandResult _publish(CommandResult result, Object? stamp) {
    try {
      if (isContextCurrent?.call(stamp) ?? true) onResult?.call(result);
    } catch (_) {
      // UI stamp/sink failure cannot escape a fire-and-forget menu action,
      // publish stale feedback, recurse, or print the originating exception.
    }
    return result;
  }
}
