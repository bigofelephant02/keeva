import 'dart:async';

import 'package:flutter/services.dart';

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
  }) : _choose = choose,
       _reopen = reopen,
       _readLastOpened = readLastOpened,
       _selectionId = selectionId,
       _retainedSelection = retainedSelection,
       _release = release;

  final Future<T?> Function() _choose;
  final Future<T> Function(String) _reopen;
  final Future<RecentLocation?> Function() _readLastOpened;

  final String Function(T) _selectionId;
  final String? Function() _retainedSelection;
  final Future<void> Function(String) _release;

  int _revision = 0;
  int _selectionIntent = 0;
  bool _restoring = true;
  bool get restoring => _restoring;

  Future<bool> open({
    required String? recentId,
    required bool Function() isCurrent,
    Future<bool> Function()? prepare,
    void Function()? onPrepared,
    required FutureOr<void> Function(T) adopt,
  }) async {
    if (!isCurrent()) return false;
    final intent = ++_selectionIntent;
    bool current() => intent == _selectionIntent && isCurrent();
    if (prepare != null && (!await prepare() || !current())) return false;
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
    required FutureOr<void> Function(T) adopt,
  }) async {
    try {
      if (!isCurrent()) return false;
      await adopt(selected);
    } finally {
      await releaseUnretained(selected);
    }
    return isCurrent();
  }

  Future<R?> rememberAdoptedSelection<R>(
    T selected, {
    required bool Function() isCurrent,
    required Future<R> Function(String) remember,
    required void Function(String message) onFailure,
  }) async {
    final id = _selectionId(selected);
    bool current() => isCurrent() && _retainedSelection() == id;
    if (!current()) return null;
    try {
      final result = await remember(id);
      return current() ? result : null;
    } on Exception {
      if (current()) onFailure('未能记住本次打开的密码库。');
      return null;
    }
  }

  /// Re-read the exact current selection without consulting recent records.
  Future<T> _reload(String? selection, Future<T> Function(String) read) async {
    if (selection == null || selection.isEmpty) {
      throw const PlatformFailure(
        'file_access',
        '文件位置已失效，请重新选择密码库。',
        details: {'canReselect': true},
      );
    }
    return _readExisting(() => read(selection));
  }

  Future<T?> reloadCurrent(
    String? selection, {
    required Future<T> Function(String) read,
    required bool Function() isCurrent,
  }) async {
    if (!isCurrent()) return null;
    final selected = await _reload(selection, read);
    if (isCurrent()) return selected;
    await releaseUnretained(selected);
    return null;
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
    required Future<void> Function(String) open,
    void Function(PlatformException)? onFailure,
  }) async {
    bool current() => active() && isCurrent();
    final selectionIntent = _selectionIntent;
    final revision = ++_revision;
    bool canRestore() =>
        revision == _revision &&
        selectionIntent == _selectionIntent &&
        current() &&
        canReopen();
    try {
      final bool restore;
      try {
        restore = await readPreference();
      } on PlatformException catch (failure) {
        if (canRestore()) {
          if (onFailure == null) rethrow;
          onFailure(failure);
        }
        return;
      }
      if (!restore || !canRestore()) return;
      final RecentLocation? location;
      try {
        location = await _readLastOpened();
      } on PlatformFailure catch (failure) {
        if (canRestore()) {
          final issue = PlatformException(
            code: failure.code,
            message: '暂时无法读取上次打开的密码库。',
          );
          if (onFailure == null) throw issue;
          onFailure(issue);
        }
        return;
      }
      if (!canRestore()) return;
      if (location != null) await open(location.id);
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
  } catch (_) {
    // Cleanup cannot change the result of the active selection.
  }
}

extension VaultSelectionCommands on ActionRegistry {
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
      AppCommand.newVault,
      AppCommand.lock,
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
  }
}
