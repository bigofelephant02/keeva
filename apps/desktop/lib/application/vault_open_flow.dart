import 'dart:async';

import '../platform/contracts.dart';
import 'action_registry.dart';

/// Shared selection and startup policy. The host adopts the returned source
/// using its existing session lifecycle and file authority.
class VaultOpenFlow<T> {
  VaultOpenFlow({
    required Future<T?> Function() choose,
    required Future<T> Function(String) reopen,
    required Future<RecentLocation?> Function() readLastOpened,
    required String Function(T) selectionId,
    required String? Function() retainedSelection,
    required Future<void> Function(String) release,
    required Future<void> Function(String) remember,
    required void Function(String) onRememberFailure,
  }) : _choose = choose,
       _reopen = reopen,
       _readLastOpened = readLastOpened,
       _selectionId = selectionId,
       _retainedSelection = retainedSelection,
       _release = release,
       _remember = remember,
       _onRememberFailure = onRememberFailure;

  final Future<T?> Function() _choose;
  final Future<T> Function(String) _reopen;
  final Future<RecentLocation?> Function() _readLastOpened;

  final String Function(T) _selectionId;
  final String? Function() _retainedSelection;
  final Future<void> Function(String) _release;
  final Future<void> Function(String) _remember;
  final void Function(String) _onRememberFailure;

  int _revision = 0;
  int _selectionIntent = 0;
  bool _restoring = true;
  bool get restoring => _restoring;

  /// A manual replacement supersedes pending startup restoration immediately.
  Future<bool Function()?> prepareSelectionChange({
    required bool Function() isCurrent,
    Future<bool> Function()? prepare,
  }) async {
    if (!isCurrent()) return null;
    final intent = ++_selectionIntent;
    bool current() => intent == _selectionIntent && isCurrent();
    if (prepare != null && !await prepare()) return null;
    return current() ? current : null;
  }

  Future<bool> open({
    required String? recentId,
    required bool Function() isCurrent,
    Future<bool> Function()? prepare,
    void Function()? onPrepared,
    bool Function()? startupIsCurrent,
    required FutureOr<void> Function(T, bool Function() isCurrent) adopt,
  }) async {
    final bool Function()? current;
    if (startupIsCurrent == null) {
      current = await prepareSelectionChange(isCurrent: isCurrent, prepare: prepare);
    } else {
      bool startupCurrent() => startupIsCurrent() && isCurrent();
      if (!startupCurrent() || (prepare != null && !await prepare())) return false;
      current = startupCurrent;
    }
    if (current == null || !current()) return false;
    onPrepared?.call();
    if (!current()) return false;
    final selected = recentId == null
        ? await _choose()
        : await _readExisting(() => _reopen(recentId));
    if (selected == null) return current();
    return adoptSelection(selected, isCurrent: current, adopt: adopt);
  }

  Future<bool> adoptSelection(
    T selected, {
    required bool Function() isCurrent,
    required FutureOr<void> Function(T, bool Function() isCurrent) adopt,
    bool remember = true,
    Future<void> Function(bool Function() isCurrent)? afterAdoption,
  }) async {
    try {
      if (!isCurrent()) return false;
      await adopt(selected, isCurrent);
      if (remember) await _rememberAdoptedSelection(selected, isCurrent);
    } finally {
      await releaseUnretained(selected);
    }
    final id = _selectionId(selected);
    bool retained() => isCurrent() && _retainedSelection() == id;
    if (afterAdoption != null) {
      if (!retained()) return false;
      await afterAdoption(retained);
    }
    return isCurrent();
  }

  Future<void> _rememberAdoptedSelection(
    T selected,
    bool Function() isCurrent,
  ) async {
    final id = _selectionId(selected);
    bool current() => isCurrent() && _retainedSelection() == id;
    if (!current()) return;
    try {
      await _remember(id);
    } on Exception {
      if (current()) _onRememberFailure('未能记住本次打开的密码库。');
    }
  }

  /// Re-read the exact selection and take ownership of the result in one step.
  Future<bool> reloadAndAdopt(
    String? selection, {
    required Future<T> Function(String) read,
    required bool Function() isCurrent,
    required FutureOr<void> Function(T, bool Function() isCurrent) adopt,
    bool remember = true,
    Future<void> Function(bool Function() isCurrent)? afterAdoption,
  }) async {
    if (!isCurrent()) return false;
    if (selection == null || selection.isEmpty) {
      throw const PlatformFailure(
        'file_access',
        '文件位置已失效，请重新选择密码库。',
        details: {'canReselect': true},
      );
    }
    final selected = await _readExisting(() => read(selection));
    return adoptSelection(
      selected,
      isCurrent: isCurrent,
      adopt: adopt,
      remember: remember,
      afterAdoption: afterAdoption,
    );
  }

  /// A late result or failed adoption must never close the active selection.
  Future<void> releaseUnretained(T selected) async {
    final id = _selectionId(selected);
    if (_retainedSelection() == id) return;
    await releaseRetiredVaultSelection(() => _release(id));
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

  Future<void> restore({
    required Future<bool> Function() readPreference,
    required bool Function() active,
    required bool Function() isCurrent,
    required void Function() changed,
    required bool Function() canReopen,
    required Future<void> Function(String, bool Function()) open,
    required void Function(PlatformFailure) onFailure,
  }) async {
    bool current() => active() && isCurrent();
    final selectionIntent = _selectionIntent;
    final revision = ++_revision;
    bool startupIsCurrent() =>
        revision == _revision &&
        selectionIntent == _selectionIntent &&
        current();
    bool canRestore() => startupIsCurrent() && canReopen();
    try {
      final bool restore;
      try {
        restore = await readPreference();
      } on PlatformFailure catch (failure) {
        if (canRestore()) onFailure(failure);
        return;
      }
      if (!restore || !canRestore()) return;
      final RecentLocation? location;
      try {
        location = await _readLastOpened();
      } on PlatformFailure catch (failure) {
        if (canRestore()) {
          onFailure(PlatformFailure(
            failure.code,
            '暂时无法读取上次打开的密码库。',
          ));
        }
        return;
      }
      if (!canRestore()) return;
      if (location != null) await open(location.id, startupIsCurrent);
    } finally {
      if (revision == _revision) {
        _restoring = false;
        if (active()) changed();
      }
    }
  }
}

/// A retired selection may already have been released by its platform.
Future<void> releaseRetiredVaultSelection(Future<void> Function() release) async {
  try {
    await release();
  } on Exception {
    // An operational cleanup failure must not change the active selection.
  }
}

/// Borrow the window's selection commands without registering another owner.
Map<AppCommand, CommandBinding> vaultSelectionBindings(
  ActionRegistry window, {
  required bool Function() canChangeSelection,
  required bool Function() canLock,
}) => {
  for (final command in [AppCommand.open, AppCommand.newVault, AppCommand.lock])
    if (window.bindings.containsKey(command))
      command: CommandBinding.withResult(
        enabled: () =>
            (command == AppCommand.lock ? canLock() : canChangeSelection()) &&
            window.isEnabled(command),
        execute: () => window.invoke(command),
      ),
};
