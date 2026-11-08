import 'dart:async';

import '../platform/contracts.dart';
import 'action_registry.dart';

/// Shared selection and startup policy. The host adopts the returned source
/// using its existing session lifecycle and file authority.
class VaultOpenFlow<T> {
  VaultOpenFlow({
    required Future<T?> Function() choose,
    required Future<T> Function(String) reopen,
    required Future<T> Function(String) reload,
    required Future<List<RecentLocation>> Function() readRecent,
  }) : _choose = choose,
       _reopen = reopen,
       _reload = reload,
       _readRecent = readRecent;

  final Future<T?> Function() _choose;
  final Future<T> Function(String) _reopen, _reload;
  final Future<List<RecentLocation>> Function() _readRecent;

  int _revision = 0;
  int _selectionIntent = 0;
  bool _restoring = true;
  bool get restoring => _restoring;
  bool _clearing = false;
  bool get clearing => _clearing;
  List<RecentLocation> records = const [];
  String? error;

  Future<bool> open({
    required String? recentId,
    required bool Function() isCurrent,
    Future<bool> Function()? prepare,
    Future<T?> Function()? choose,
    void Function()? recentChanged,
    required FutureOr<void> Function(T) adopt,
    required Future<void> Function(T) release,
  }) async {
    if (!isCurrent()) return false;
    _selectionIntent++;
    if (prepare != null && (!await prepare() || !isCurrent())) return false;
    final selected = recentId == null
        ? await (choose ?? _choose)()
        : await _readExisting(() => _reopen(recentId));
    if (selected == null) return isCurrent();
    if (!isCurrent()) {
      await releaseRetiredVaultSelection(() => release(selected));
      return false;
    }
    await adoptSelection(
      selected,
      isCurrent: isCurrent,
      adopt: adopt,
      recentChanged: recentChanged,
    );
    return isCurrent();
  }

  Future<void> adoptSelection(
    T selected, {
    required bool Function() isCurrent,
    required FutureOr<void> Function(T) adopt,
    void Function()? recentChanged,
  }) async {
    await adopt(selected);
    if (recentChanged != null && isCurrent()) {
      await refresh(active: isCurrent, changed: recentChanged);
    }
  }

  /// Re-read the exact current selection without consulting recent records.
  Future<T> reload(String? selection) async {
    if (selection == null || selection.isEmpty) {
      throw const PlatformFailure(
        'file_access',
        '文件位置已失效，请重新选择密码库。',
        details: {'canReselect': true},
      );
    }
    return _readExisting(() => _reload(selection));
  }

  Future<T?> reloadCurrent(
    String? selection, {
    required bool Function() isCurrent,
    required Future<void> Function(T) release,
  }) async {
    if (!isCurrent()) return null;
    final selected = await reload(selection);
    if (isCurrent()) return selected;
    await releaseRetiredVaultSelection(() => release(selected));
    return null;
  }

  Future<T> _readExisting(Future<T> Function() read) async {
    try {
      return await read();
    } on PlatformFailure catch (failure) {
      final details = failure.details;
      if (failure.code != 'file_access' ||
          (details is Map && details['canReselect'] is bool)) {
        rethrow;
      }
      throw PlatformFailure(
        failure.code,
        failure.message,
        details: {if (details is Map) ...details, 'canReselect': true},
      );
    }
  }

  Future<bool> refresh({
    required bool Function() active,
    required void Function() changed,
  }) async {
    final revision = ++_revision;
    List<RecentLocation> values;
    String? failure;
    try {
      values = await _readRecent();
    } catch (_) {
      values = const [];
      failure = '暂时无法读取最近记录。';
    }
    if (revision != _revision || !active()) return false;
    records = values;
    error = failure;
    changed();
    return true;
  }

  Future<void> clear({
    required Future<void> Function() removeAll,
    required bool Function() active,
    required void Function() changed,
    void Function()? onCleared,
  }) async {
    if (_clearing || !active()) return;
    _clearing = true;
    // A restore started before this explicit action must never reopen an old record.
    _revision++;
    changed();
    try {
      await removeAll();
      if (!active()) return;
      onCleared?.call();
      await refresh(active: active, changed: changed);
    } finally {
      _clearing = false;
      if (active()) changed();
    }
  }

  Future<void> forget({
    required Future<bool> Function() remove,
    required bool Function() active,
    required void Function() changed,
    required bool Function() canClose,
    required Future<bool> Function() close,
    required Future<void> Function(String) open,
  }) async {
    // A pending startup restore must not reopen a record while it is being removed.
    _selectionIntent++;
    final removedCurrent = await remove();
    final refreshRevision = _revision + 1;
    final refreshed = await refresh(active: active, changed: changed);
    if (!removedCurrent || !canClose() || !await close()) return;
    if (!active() || !refreshed || refreshRevision != _revision) return;
    final next = records.firstOrNull?.id;
    if (next != null && next.isNotEmpty) await open(next);
  }

  Future<void> restore({
    required Future<bool> Function() readPreference,
    required bool Function() active,
    required bool Function() isCurrent,
    required void Function() changed,
    required bool Function() canReopen,
    required Future<void> Function(String) open,
  }) async {
    bool current() => active() && isCurrent();
    final selectionIntent = _selectionIntent;
    try {
      final revision = _revision;
      final restore = await readPreference();
      if (_clearing || !current() || revision != _revision) return;
      final refreshRevision = _revision + 1;
      final refreshed = await refresh(active: current, changed: changed);
      if (!refreshed ||
          refreshRevision != _revision ||
          !restore ||
          selectionIntent != _selectionIntent ||
          !current() ||
          !canReopen()) {
        return;
      }
      final id = records.firstOrNull?.id;
      if (id != null && id.isNotEmpty) await open(id);
    } finally {
      _restoring = false;
      if (active()) changed();
    }
  }
}

/// A retired selection may already have been released by its platform.
Future<void> releaseRetiredVaultSelection(Future<void> Function() release) async {
  try {
    await release();
  } catch (_) {
    // Cleanup cannot change the result of the active selection.
  }
}

extension RecentVaultCommands on ActionRegistry {
  /// The content workspace borrows its window's selection commands without
  /// rebuilding their policy or falling back to another file provider.
  void bindVaultSelectionOwner(
    ActionRegistry? window, {
    required bool Function() canChangeSelection,
    required bool Function() canLock,
  }) {
    if (window == null) return;
    for (final command in [
      AppCommand.open,
      AppCommand.closeVault,
      AppCommand.newVault,
      AppCommand.lock,
      AppCommand.openRecent,
      AppCommand.clearRecent,
    ]) {
      bindings.remove(command);
      if (!window.bindings.containsKey(command)) continue;
      bindings[command] = CommandBinding.withResult(
        enabled: () =>
            (command == AppCommand.lock ? canLock() : canChangeSelection()) &&
            window.isEnabled(command),
        execute: () => window.invoke(command),
      );
    }

    for (final command in [selectRecentVaultCommand, forgetRecentVaultCommand]) {
      registerArgument(
        command,
        ArgumentBinding<String>.withResult(
          enabled: (id) => canChangeSelection() && window.isArgumentEnabled(command, id),
          execute: (id) => window.invokeArgument(command, id),
        ),
      );
    }
  }

  void registerRecentVaultCommands({
    required bool Function() enabled,
    required Future<void> Function(String id) select,
    required Future<void> Function(String id) forget,
    required Future<void> Function() showPicker,
    required Future<void> Function() clear,
    required bool Function() hasReadableRecords,
  }) {
    bindings[AppCommand.openRecent] = CommandBinding(
      enabled: enabled,
      execute: showPicker,
    );
    bindings[AppCommand.clearRecent] = CommandBinding(
      enabled: () => enabled() && hasReadableRecords(),
      execute: clear,
    );
    bool accepts(String id) => id.isNotEmpty && enabled();
    registerArgument(
      selectRecentVaultCommand,
      ArgumentBinding<String>(enabled: accepts, execute: select),
    );
    registerArgument(
      forgetRecentVaultCommand,
      ArgumentBinding<String>(enabled: accepts, execute: forget),
    );
  }
}
