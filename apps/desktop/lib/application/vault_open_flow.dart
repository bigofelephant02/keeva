import 'dart:async';

import 'package:flutter/services.dart' show PlatformException;

import '../bridge/vault_creation.dart' show vaultCreatedNotOpened;
import '../platform/contracts.dart';
import 'action_registry.dart';
import 'window_session.dart';

({String? message, bool canReselect})? vaultFileFailureFeedback(Object failure) {
  final fields = switch (failure) {
    PlatformFailure() => (failure.code, failure.message, failure.details),
    PlatformException() => (failure.code, failure.message, failure.details),
    _ => null,
  };
  if (fields == null) return null;
  final (code, message, details) = fields;
  final canReselect = vaultAccessCanReselect(code, details);
  return (
    message: message ?? (canReselect ? vaultReselectionMessage : null),
    canReselect: canReselect,
  );
}

typedef CommitVaultSelection = bool Function({void Function()? revokeCapabilities});
typedef PublishVaultSelection = void Function(
  VaultLocation location, {
  required bool refreshing,
  void Function()? revokeCapabilities,
});

abstract interface class VaultOpening {
  String? get candidateFileFailure;
  List<RecentVaultLocation> get recentVaults;
  Set<String> get unavailableRecentVaults;
  Future<bool> requestRecent(String id);
  Future<void> refreshRecent();
  bool get opening;
  bool get selecting;
  bool get restoring;
  Future<bool> requestOpen();
  Future<void> restore({
    required Future<bool> Function() readPreference,
    required bool Function() active,
    required void Function() changed,
    required bool Function() canReopen,
  });
}

/// Shared selection and startup policy. The host adopts the returned source
/// using its existing session lifecycle and file authority.
class VaultOpenFlow<T extends VaultLocation> implements VaultOpening {
  factory VaultOpenFlow.forWindow({
    required WindowSessionController session,
    required bool Function() isWindowActive,
    required VaultSelectionAccess<T> files,
    required Future<T> Function(VaultLocation) resolveCreated,
    required Future<bool> Function(bool Function()) prepareReplacement,
    FutureOr<void> Function(T, bool Function(), CommitVaultSelection)? adopt,
    void Function()? revokeSelectionCapabilities,
    required bool Function() canOpen,
    required void Function(Object) onOpenFailure,
    void Function()? onOpeningChanged,
    void Function()? onSelectionStarted,
    void Function(String)? onReleaseFailure,
    required void Function(String) onRememberFailure,
  }) => VaultOpenFlow<T>(
    files: files,
    resolveCreated: resolveCreated,
    prepareReplacement: prepareReplacement,
    adopt: adopt,
    publishSelection: session.publishSelection,
    revokeSelectionCapabilities: revokeSelectionCapabilities,
    windowOperation: () => isWindowActive() ? session.value.operation : -1,
    canOpen: canOpen,
    onOpenFailure: onOpenFailure,
    onOpeningChanged: onOpeningChanged,
    onSelectionStarted: onSelectionStarted,
    advanceSelection: session.advanceKeepingWorkspace,
    currentSelection: () => isWindowActive() ? session.selectedSource : null,
    retainedSelection: () => isWindowActive() ? session.retainedSelection : null,
    onReleased: (selection) {
      if (isWindowActive()) session.clearReleasedCandidate(selection);
    },
    onReleaseFailure: onReleaseFailure,
    onRememberFailure: onRememberFailure,
  );

  VaultOpenFlow({
    required VaultSelectionAccess<T> files,
    required Future<T> Function(VaultLocation) resolveCreated,
    required Future<bool> Function(bool Function() isCurrent) prepareReplacement,
    FutureOr<void> Function(
      T,
      bool Function() isCurrent,
      CommitVaultSelection commit,
    )? adopt,
    required PublishVaultSelection publishSelection,
    void Function()? revokeSelectionCapabilities,
    required int Function() windowOperation,
    required bool Function() canOpen,
    required void Function(Object) onOpenFailure,
    void Function()? onOpeningChanged,
    void Function()? onSelectionStarted,
    int Function()? advanceSelection,
    required String? Function() currentSelection,
    required String? Function() retainedSelection,
    void Function(String)? onReleased,
    void Function(String)? onReleaseFailure,
    required void Function(String) onRememberFailure,
  }) : _files = files,
       _resolveCreated = resolveCreated,
       _prepareReplacement = prepareReplacement,
       _adopt = adopt,
       _publishSelection = publishSelection,
       _revokeSelectionCapabilities = revokeSelectionCapabilities,
       _windowOperation = windowOperation,
       _canOpen = canOpen,
       _onOpenFailure = onOpenFailure,
       _onOpeningChanged = onOpeningChanged,
       _onSelectionStarted = onSelectionStarted,
       _advanceSelection = advanceSelection,
       _currentSelection = currentSelection,
       _retainedSelection = retainedSelection,
       _onReleased = onReleased,
       _onReleaseFailure = onReleaseFailure,
       _onRememberFailure = onRememberFailure;

  final VaultSelectionAccess<T> _files;
  final Future<T> Function(VaultLocation) _resolveCreated;
  final Future<bool> Function(bool Function()) _prepareReplacement;
  final FutureOr<void> Function(T, bool Function(), CommitVaultSelection)? _adopt;
  final PublishVaultSelection _publishSelection;
  final void Function()? _revokeSelectionCapabilities;
  final int Function() _windowOperation;
  final bool Function() _canOpen;
  final void Function(Object) _onOpenFailure;
  final void Function()? _onOpeningChanged;
  final void Function()? _onSelectionStarted;
  final int Function()? _advanceSelection;
  final String? Function() _currentSelection;
  String? get currentSelection => _currentSelection();
  final String? Function() _retainedSelection;
  final void Function(String)? _onReleased;
  final void Function(String)? _onReleaseFailure;
  final void Function(String) _onRememberFailure;

  final _pendingReleases = <String>{};
  final _releasesInProgress = <String, Future<void>>{};
  int _revision = 0;
  int _selectionIntent = 0;
  @override
  String? candidateFileFailure;
  @override
  List<RecentVaultLocation> recentVaults = const [];
  @override
  final unavailableRecentVaults = <String>{};
  int _recentRequest = 0;

  VaultRecentAccess<T>? get _history => switch (_files) {
    final VaultRecentAccess<T> history => history,
    _ => null,
  };

  @override
  Future<void> refreshRecent() async {
    final history = _history;
    if (history == null) return;
    final operation = _windowOperation();
    if (operation < 0) return;
    final request = ++_recentRequest;
    try {
      final locations = await history.recentVaults();
      if (request != _recentRequest || operation != _windowOperation()) return;
      recentVaults = locations;
      unavailableRecentVaults.retainAll(locations.map((item) => item.id));
      _onOpeningChanged?.call();
    } on PlatformFailure {
      // An unavailable list does not affect the active file or startup restore.
    }
  }

  @override
  Future<bool> requestRecent(String id) async {
    final history = _history;
    if (history == null) {
      // TODO: Register recent-file persistence and reopening on the other hosts.
      throw UnimplementedError('Recent vault access is not registered for this host');
    }
    return _requestOpen(
      recentId: id,
      readLocation: (selection) =>
          _readExisting(() => history.reopenRecent(id, currentSelection: selection)),
    );
  }
  bool _restoring = true;
  bool get restoring => _restoring;
  bool Function()? _openingIsCurrent;
  bool get opening => _openingIsCurrent?.call() ?? false;
  bool Function()? _selectingIsCurrent;
  bool get selecting => _selectingIsCurrent?.call() ?? false;

  /// A new manual replacement supersedes startup restoration. A retry keeps
  /// the original intent so its Rust request can keep using the same grant.
  Future<bool Function()?> prepareSelectionChange({
    required bool Function() isCurrent,
    bool Function()? resume,
  }) async {
    if (!isCurrent()) return null;
    final intent = resume == null ? ++_selectionIntent : _selectionIntent;
    bool current() =>
        intent == _selectionIntent && isCurrent() && (resume?.call() ?? true);
    return _prepareCurrentSelection(current);
  }

  Future<bool Function()?> _prepareCurrentSelection(bool Function() current) async {
    if (!current()) return null;
    for (final id in _pendingReleases.toList()) {
      if (_retainedSelection() == id) continue;
      await releaseUnretainedSelection(id);
      if (!current()) return null;
      if (_pendingReleases.contains(id)) {
        throw const PlatformFailure('file_access', '无法完成旧文件授权的清理。');
      }
    }
    if (!await _prepareReplacement(current)) return null;
    return current() ? current : null;
  }

  Future<bool> open({
    Future<T?> Function(String? currentSelection)? readLocation,
    required bool Function() isCurrent,
    void Function()? onSelectionStarted,
    bool Function()? startupIsCurrent,
  }) async {
    final bool Function()? current;
    if (startupIsCurrent == null) {
      current = await prepareSelectionChange(isCurrent: isCurrent);
    } else {
      bool startupCurrent() => startupIsCurrent() && isCurrent();
      current = await _prepareCurrentSelection(startupCurrent);
    }
    if (current == null || !current()) return false;
    _selectingIsCurrent = isCurrent;
    try {
      onSelectionStarted?.call();
      if (!current()) return false;
      final selection = currentSelection;
      final selected = readLocation == null
          ? await _files.choose(currentSelection: selection)
          : await readLocation(selection);
      if (selected == null) return false;
      return await adoptSelection(selected, isCurrent: current);
    } finally {
      if (identical(_selectingIsCurrent, isCurrent)) _selectingIsCurrent = null;
    }
  }

  Future<bool> adoptSelection(
    T selected, {
    required bool Function() isCurrent,
    bool remember = true,
    bool refreshing = false,
  }) async {
    final id = selected.selection;
    String? replaced;
    var committed = false;
    // Capture the old grant at the ownership transfer, before notifying
    // listeners that may retire the newly published selection.
    bool commit({void Function()? revokeCapabilities}) {
      if (committed) throw StateError('The vault selection has already been committed');
      if (!isCurrent()) return false;
      committed = true;
      replaced = _retainedSelection();
      _publishSelection(
        selected,
        refreshing: refreshing,
        revokeCapabilities: revokeCapabilities ?? _revokeSelectionCapabilities,
      );
      return true;
    }
    try {
      if (!isCurrent()) return false;
      if (refreshing && _retainedSelection() != id) {
        throw StateError('A source refresh must retain the current selection');
      }
      if (selected case final PreparedVaultLocation prepared) {
        await prepared.adopt();
        if (!isCurrent()) return false;
      }
      try {
        final adopt = _adopt;
        if (adopt == null) {
          commit();
        } else {
          await adopt(selected, isCurrent, commit);
        }
      } finally {
        final previous = replaced;
        if (previous != null && previous != id) {
          await releaseUnretainedSelection(previous);
        }
      }
      if (!committed) return false;
      if (remember) await _rememberAdoptedSelection(selected, isCurrent);
    } finally {
      await releaseUnretained(selected);
    }
    return isCurrent() && _retainedSelection() == id;
  }

  /// Transfers an already created file without retrying its creation.
  Future<bool> adoptCreated(
    VaultLocation location, {
    required String? originalSelection,
    required bool Function() isCurrent,
    required Future<void> Function() finishTransfer,
    required Future<void> Function(bool Function() isCurrent) afterAdoption,
  }) async {
    final selection = location.selection;
    bool current() {
      if (!isCurrent()) return false;
      final selected = currentSelection;
      // The host can retire the previous selection during authorization transfer.
      return selected == null || selected == originalSelection || selected == selection;
    }
    final bool adopted;
    try {
      adopted = await reloadAndAdopt(
        selection,
        read: (_) => _resolveCreated(location),
        isCurrent: current,
        ownsSelection: true,
      );
    } on UnimplementedError {
      rethrow;
    } catch (_) {
      throw vaultCreatedNotOpened();
    }
    bool retained() => current() && _retainedSelection() == selection;
    if (!adopted || !retained()) return false;
    await finishTransfer();
    if (!retained()) return false;
    await afterAdoption(retained);
    // Authentication can advance the operation while retaining this selection.
    return _retainedSelection() == selection;
  }

  Future<void> _rememberAdoptedSelection(
    T selected,
    bool Function() isCurrent,
  ) async {
    final id = selected.selection;
    bool current() => isCurrent() && _retainedSelection() == id;
    if (!current()) return;
    try {
      await _files.remember(id);
      if (current()) await refreshRecent();
    } on PlatformFailure catch (failure) {
      if (current()) _onRememberFailure(failure.message);
    } on Exception {
      if (current()) _onRememberFailure('未能记住本次打开的密码库。');
    }
  }

  /// Re-read the exact selection and take ownership of the result in one step.
  Future<bool> reloadAndAdopt(
    String? selection, {
    required Future<T> Function(String) read,
    required bool Function() isCurrent,
    bool remember = true,
    bool ownsSelection = false,
    bool refreshing = false,
  }) async {
    T? selected;
    try {
      if (!isCurrent()) return false;
      if (selection == null || selection.isEmpty) {
        throw const PlatformFailure.reselectVault(
          '文件位置已失效，请重新选择密码库。',
        );
      }
      final reloaded = await _readExisting(() => read(selection));
      if (reloaded.selection != selection) {
        await releaseUnretained(reloaded);
        if (!isCurrent()) return false;
        throw const PlatformFailure.reselectVault(
          '返回的文件与所选密码库不一致，请重新选择。',
        );
      }
      selected = reloaded;
      return await adoptSelection(
        selected,
        isCurrent: isCurrent,
        remember: remember,
        refreshing: refreshing,
      );
    } finally {
      if (ownsSelection && selection != null && selection.isNotEmpty &&
          selected?.selection != selection) {
        await releaseUnretainedSelection(selection);
      }
    }
  }

  /// A late result or failed adoption must never close the active selection.
  Future<void> releaseUnretained(T selected) =>
      releaseUnretainedSelection(selected.selection);

  Future<void> releaseUnretainedSelection(String id) {
    if (_retainedSelection() == id) return Future.value();
    final operation = _windowOperation();
    _pendingReleases.add(id);
    return _releasesInProgress.putIfAbsent(
      id,
      () => Future<void>.microtask(() => _releaseSelection(id, operation))
          .whenComplete(() {
            _releasesInProgress.remove(id);
          }),
    );
  }

  Future<void> _releaseSelection(String id, int operation) async {
    if (_retainedSelection() == id) return;
    bool current() => _windowOperation() == operation && _retainedSelection() != id;
    try {
      await _files.release(id);
      _pendingReleases.remove(id);
    } on Exception {
      if (current()) {
        _onReleaseFailure?.call('无法完成旧文件授权的清理。');
      }
      return;
    }
    if (current()) {
      _onReleased?.call(id);
    }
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

  Future<bool> requestOpen() => _requestOpen();

  Future<bool> _requestOpen({
    Future<T?> Function(String? currentSelection)? readLocation,
    bool Function()? startupIsCurrent,
    String? recentId,
  }) async {
    if (opening || !_canOpen()) return false;
    candidateFileFailure = null;
    var selectionStarted = false;
    var operation = _windowOperation();
    final current = () => operation == _windowOperation();
    _openingIsCurrent = current;
    try {
      _onOpeningChanged?.call();
      final opened = await open(
        readLocation: readLocation,
        startupIsCurrent: startupIsCurrent,
        isCurrent: current,
        onSelectionStarted: () {
          selectionStarted = true;
          if (_advanceSelection != null) operation = _advanceSelection();
          _onSelectionStarted?.call();
        },
      );
      if (opened && recentId != null) unavailableRecentVaults.remove(recentId);
      return opened;
    } on UnimplementedError {
      rethrow;
    } catch (failure) {
      if (current()) {
        final (code, details) = switch (failure) {
          PlatformFailure() => (failure.code, failure.details),
          PlatformException() => (failure.code, failure.details),
          _ => (null, null),
        };
        final invalidFormat = code == 'core_6' || code == 'core_7';
        if (selectionStarted && recentId != null &&
            (invalidFormat || vaultFileFailureFeedback(failure)?.canReselect == true)) {
          unavailableRecentVaults.add(recentId);
        }
        if (selectionStarted && startupIsCurrent == null &&
            (code == 'file_access' || invalidFormat || code == 'core_9')) {
          final reason = code == 'file_access'
              ? (details is Map ? details['fileReason'] : null)
              : code;
          candidateFileFailure = switch (reason) {
            'permissionDenied' => '没有权限读取所选密码库。',
            'notFound' => '找不到所选密码库文件。',
            'resourceLimit' || 'core_9' => '所选密码库超过可处理的大小。',
            'core_6' => '所选文件不是可读取的密码库。',
            'core_7' => '暂不支持所选密码库的格式。',
            'conflict' => '所选密码库在读取期间发生了变化。',
            _ => '无法读取所选密码库。',
          };
        } else {
          _onOpenFailure(failure);
        }
      }
      return false;
    } finally {
      if (identical(_openingIsCurrent, current)) {
        _openingIsCurrent = null;
        if (current()) _onOpeningChanged?.call();
      }
    }
  }

  Future<void> restore({
    required Future<bool> Function() readPreference,
    required bool Function() active,
    required void Function() changed,
    required bool Function() canReopen,
  }) async {
    final operation = _windowOperation();
    final selectionIntent = _selectionIntent;
    final revision = ++_revision;
    // Once opening starts, that operation owns its window generation. The
    // startup request still owns the restore revision and selection intent.
    bool startupIsCurrent() =>
        revision == _revision &&
        selectionIntent == _selectionIntent &&
        active();
    bool canRestore() =>
        startupIsCurrent() &&
        _windowOperation() == operation &&
        _retainedSelection() == null &&
        canReopen();
    try {
      final bool restore;
      try {
        restore = await readPreference();
      } on PlatformFailure catch (failure) {
        if (canRestore()) _onOpenFailure(failure);
        return;
      }
      if (!restore || !canRestore()) return;
      final String? locator;
      try {
        locator = await _files.lastOpened();
      } on PlatformFailure catch (failure) {
        if (canRestore()) {
          _onOpenFailure(PlatformFailure(
            failure.code,
            '暂时无法读取上次打开的密码库。',
          ));
        }
        return;
      }
      if (!canRestore()) return;
      if (locator case final String savedLocator) {
        await _requestOpen(
          recentId: _history == null ? null : savedLocator,
          readLocation: (selection) => _readExisting(
            () => _files.reopen(savedLocator, currentSelection: selection),
          ),
          startupIsCurrent: startupIsCurrent,
        );
      }
    } finally {
      if (revision == _revision) {
        _restoring = false;
        if (active()) changed();
        if (active()) unawaited(refreshRecent());
      }
    }
  }
}

Map<AppCommand, CommandBinding> vaultEntryCommands({
  required bool Function() canChangeSelection,
  required Future<bool> Function() open,
  required bool Function() hasOpenFeedback,
  required FutureOr<void> Function() create,
  required bool Function() canLock,
  required FutureOr<void> Function() lock,
}) => {
  AppCommand.open: CommandBinding.withResult(
    enabled: canChangeSelection,
    execute: () async {
      if (await open()) return const CommandResult.completed();
      return hasOpenFeedback()
          ? const CommandResult.handled()
          : const CommandResult.cancelled();
    },
  ),
  AppCommand.newVault: CommandBinding(
    enabled: canChangeSelection,
    execute: create,
  ),
  AppCommand.lock: CommandBinding(enabled: canLock, execute: lock),
};
