import 'dart:async';
import 'dart:convert';

import 'package:crypto/crypto.dart';

import 'package:flutter/services.dart' show PlatformException;

import '../bridge/vault_creation.dart' show vaultCreatedNotOpened;
import '../platform/contracts.dart';
import '../src/rust/api.dart' as handoff;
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
  Future<void> removeRecent(String id);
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
    VaultRecentHistory? history,
    Future<String?> Function(T)? selectedFormat,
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
    history: history,
    selectedTitle: () => session.vaultTitle,
    selectedFormat: selectedFormat,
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
    VaultRecentHistory? history,
    Future<String?> Function(T)? selectedFormat,
    String? Function()? selectedTitle,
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
       _history = history,
       _selectedTitle = selectedTitle,
       _selectedFormat = selectedFormat,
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
  final VaultRecentHistory? _history;
  final String? Function()? _selectedTitle;
  final Future<String?> Function(T)? _selectedFormat;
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

  late final _retirements = handoff.BridgeSelectionRetirements();
  int _revision = 0;
  int _selectionIntent = 0;
  @override
  String? candidateFileFailure;
  @override
  List<RecentVaultLocation> recentVaults = const [];
  @override
  Set<String> get unavailableRecentVaults => _recentOpenStatus.unavailable().toSet();
  late final _recentOpenStatus = handoff.BridgeRecentOpenState();
  int _recentRequest = 0;

  ({String selection, VaultFileReference file})? _currentRecent;
  Map<String, String> _recentReferences = const {};

  String _recentId(String reference) => sha256.convert(utf8.encode(reference)).toString();

  @override
  Future<void> refreshRecent() async {
    final history = _history;
    if (history == null) return;
    final operation = _windowOperation();
    if (operation < 0) return;
    final request = ++_recentRequest;
    try {
      final current = _currentRecent;
      final title = _selectedTitle?.call();
      if (history is VaultRecentNames && current != null &&
          current.selection == _retainedSelection() && title != null && title.trim().isNotEmpty) {
        try {
          await (history as VaultRecentNames).name(current.file.reference, title.trim());
        } on PlatformFailure {
          // Still show the existing history if the metadata update fails.
        }
      }
      final files = await history.read();
      if (request != _recentRequest || operation != _windowOperation()) return;
      _publishRecent(files);
    } on PlatformFailure {
      // History cannot affect the active file or its access.
    }
  }

  void _publishRecent(List<VaultFileReference> files) {
    final references = {for (final file in files) _recentId(file.reference): file.reference};
    _recentOpenStatus.retain(ids: references.keys.toList(growable: false));
    _recentReferences = references;
    recentVaults = files.map((file) {
      final current = _currentRecent;
      final isCurrent = current != null &&
          current.selection == _retainedSelection() &&
          file.reference == current.file.reference;
      return (
        id: _recentId(file.reference),
        filename: file.filename,
        title: file.title,
        directory: file.directory,
        format: file.format,
        current: isCurrent,
        readOnly: isCurrent ? current.file.readOnly : file.readOnly,
      );
    }).toList(growable: false);
    _onOpeningChanged?.call();
  }

  @override
  Future<void> removeRecent(String id) async {
    final history = _history;
    final reference = _recentReferences[id];
    if (history == null || reference == null || opening || _windowOperation() < 0) return;
    await history.remove(reference);
    await refreshRecent();
  }

  @override
  Future<bool> requestRecent(String id) {
    final reference = _recentReferences[id];
    if (reference == null) return Future.value(false);
    return _requestOpen(
      recentId: id,
      readLocation: (selection) =>
          _readExisting(() => _files.reopen(reference, currentSelection: selection)),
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
    final retired = await _retirements.retry(
      current: () async => current(),
      retained: (id) async => _retainedSelection() == id,
      release: (id) => _releaseSelection(id, _windowOperation()),
    );
    if (retired == null || !current()) return null;
    if (!retired) {
      throw const PlatformFailure('file_access', '无法完成旧文件授权的清理。');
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
    Object? failure;
    StackTrace? trace;
    Future<bool> transport(Future<void> Function() action) async {
      try {
        await action();
        return true;
      } catch (error, stack) {
        failure ??= error;
        trace ??= stack;
        return false;
      }
    }
    final adopted = await handoff.runSelectedSourceHandoff(
      selection: id,
      shouldRemember: remember,
      isCurrent: () async => isCurrent(),
      prepare: () => transport(() async {
        if (refreshing && _retainedSelection() != id) {
          throw StateError('A source refresh must retain the current selection');
        }
        if (selected case final PreparedVaultLocation prepared) {
          await prepared.adopt();
        }
      }),
      adopt: () async {
        await transport(() async {
          final adopt = _adopt;
          if (adopt == null) {
            commit();
          } else {
            await adopt(selected, isCurrent, commit);
          }
        });
        return handoff.BridgeSourceAdoption(committed: committed && failure == null, previous: replaced);
      },
      release: (selection) => transport(() => releaseUnretainedSelection(selection)),
      remember: () => transport(() => _rememberAdoptedSelection(selected, isCurrent)),
    );
    if (failure != null) Error.throwWithStackTrace(failure!, trace!);
    return adopted && _retainedSelection() == id;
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
    bool retained() => current() && _retainedSelection() == selection;
    Object? failure;
    StackTrace? trace;
    Future<bool> transport(Future<bool> Function() action) async {
      try {
        return await action();
      } catch (error, stack) {
        failure ??= error;
        trace ??= stack;
        return false;
      }
    }
    final adopted = await handoff.completeCreatedSourceHandoff(
      retained: () async => retained(),
      selected: () async => _retainedSelection() == selection,
      adopt: () => transport(() async {
        try {
          return await reloadAndAdopt(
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
      }),
      close: () => transport(() async {
        await finishTransfer();
        return true;
      }),
      unlock: () => transport(() async {
        await afterAdoption(retained);
        return true;
      }),
    );
    if (failure != null) Error.throwWithStackTrace(failure!, trace!);
    return adopted;
  }

  Future<void> _rememberAdoptedSelection(
    T selected,
    bool Function() isCurrent,
  ) async {
    final id = selected.selection;
    bool current() => isCurrent() && _retainedSelection() == id;
    if (!current()) return;
    try {
      final history = _history;
      if (history == null) return;
      final format = await _selectedFormat?.call(selected);
      if (!current()) return;
      final file = await history.remember(selected, format: format);
      if (current()) {
        _currentRecent = (selection: id, file: file);
        await refreshRecent();
      }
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
    T? candidate;
    Object? failure;
    StackTrace? trace;
    void observe(Object error, StackTrace stack) {
      failure = error;
      trace = stack;
    }
    final outcome = await handoff.reloadSelectedSource(
      selection: selection,
      ownsSelection: ownsSelection,
      isCurrent: isCurrent,
      read: (id) async {
        try {
          final value = await _readExisting(() => read(id));
          candidate = value;
          return value.selection;
        } catch (error, stack) {
          observe(error, stack);
          return null;
        }
      },
      adopt: () async {
        final value = candidate;
        if (value == null) return false;
        try {
          return await adoptSelection(
            value,
            isCurrent: isCurrent,
            remember: remember,
            refreshing: refreshing,
          );
        } catch (error, stack) {
          observe(error, stack);
          return false;
        }
      },
      release: (id) async {
        try {
          await releaseUnretainedSelection(id);
          return true;
        } catch (error, stack) {
          observe(error, stack);
          return false;
        }
      },
    );
    if (failure != null) Error.throwWithStackTrace(failure!, trace!);
    return switch (outcome) {
      handoff.BridgeSourceReloadOutcome.adopted => true,
      handoff.BridgeSourceReloadOutcome.notAdopted => false,
      handoff.BridgeSourceReloadOutcome.missingSelection =>
        throw const PlatformFailure.reselectVault(
          '文件位置已失效，请重新选择密码库。',
        ),
      handoff.BridgeSourceReloadOutcome.differentSelection =>
        throw const PlatformFailure.reselectVault(
          '返回的文件与所选密码库不一致，请重新选择。',
        ),
    };
  }

  /// A late result or failed adoption must never close the active selection.
  Future<void> releaseUnretainedSelection(String id) async {
    final operation = _windowOperation();
    Object? failure;
    StackTrace? stackTrace;
    await _retirements.release(
      selection: id,
      retained: (selection) async => _retainedSelection() == selection,
      release: (selection) async {
        try {
          return await _releaseSelection(selection, operation);
        } catch (error, stack) {
          failure = error;
          stackTrace = stack;
          return false;
        }
      },
    );
    if (failure != null) Error.throwWithStackTrace(failure!, stackTrace!);
  }

  Future<bool> _releaseSelection(String id, int operation) async {
    // Check again at the native boundary after the bridge's async dispatch.
    if (_retainedSelection() == id) return false;
    bool current() => _windowOperation() == operation && _retainedSelection() != id;
    try {
      await _files.release(id);
    } on Exception {
      if (current()) {
        _onReleaseFailure?.call('无法完成旧文件授权的清理。');
      }
      return false;
    }
    if (current()) _onReleased?.call(id);
    return true;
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
      if (opened && recentId != null) _recentOpenStatus.opened(id: recentId);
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
        final fileReason = details is Map ? details['fileReason'] : null;
        final feedback = _recentOpenStatus.failed(
          id: recentId,
          selectionStarted: selectionStarted,
          startup: startupIsCurrent != null,
          code: code,
          reason: fileReason is String ? fileReason : null,
          accessExpired: code != null && vaultAccessCanReselect(code, details),
        );
        candidateFileFailure = switch (feedback) {
          handoff.BridgeVaultOpenFeedback.permissionDenied => '没有权限读取所选密码库。',
          handoff.BridgeVaultOpenFeedback.missing => '找不到所选密码库文件。',
          handoff.BridgeVaultOpenFeedback.tooLarge => '所选密码库超过可处理的大小。',
          handoff.BridgeVaultOpenFeedback.invalidFormat => '所选文件不是可读取的密码库。',
          handoff.BridgeVaultOpenFeedback.unsupportedFormat => '暂不支持所选密码库的格式。',
          handoff.BridgeVaultOpenFeedback.changed => '所选密码库在读取期间发生了变化。',
          handoff.BridgeVaultOpenFeedback.unreadable => '无法读取所选密码库。',
          handoff.BridgeVaultOpenFeedback.operationFailure => null,
        };
        if (candidateFileFailure == null) _onOpenFailure(failure);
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
    Object? transportError;
    StackTrace? transportTrace;
    PlatformFailure? preferenceFailure, historyFailure;
    try {
      final result = await handoff.runRecentStartup(
        isCurrent: () async => canRestore(),
        preference: () async {
          try {
            return await readPreference();
          } on PlatformFailure catch (failure) {
            preferenceFailure = failure;
          } catch (error, trace) {
            transportError = error;
            transportTrace = trace;
          }
          return null;
        },
        history: () async {
          try {
            final files = await _history?.read() ?? const <VaultFileReference>[];
            if (!canRestore()) return null;
            _publishRecent(files);
            return files.map((file) => file.reference).toList(growable: false);
          } on PlatformFailure catch (failure) {
            historyFailure = failure;
          } catch (error, trace) {
            transportError = error;
            transportTrace = trace;
          }
          return null;
        },
        reopen: (reference) async {
          try {
            return await _requestOpen(
              recentId: _recentId(reference),
              readLocation: (selection) => _readExisting(
                () => _files.reopen(reference, currentSelection: selection),
              ),
              startupIsCurrent: startupIsCurrent,
            );
          } catch (error, trace) {
            transportError = error;
            transportTrace = trace;
            return false;
          }
        },
      );
      if (startupIsCurrent() && transportError != null) {
        Error.throwWithStackTrace(transportError!, transportTrace!);
      }
      if (!canRestore()) return;
      switch (result) {
        case handoff.BridgeRecentStartupOutcome.preferenceUnavailable:
          if (preferenceFailure != null) _onOpenFailure(preferenceFailure!);
        case handoff.BridgeRecentStartupOutcome.historyUnavailable:
          if (historyFailure case final failure?) {
            _onOpenFailure(PlatformFailure(failure.code, '暂时无法读取上次打开的密码库。'));
          }
        case handoff.BridgeRecentStartupOutcome.complete:
        case handoff.BridgeRecentStartupOutcome.revoked:
          break;
      }
    } finally {
      if (revision == _revision) {
        _restoring = false;
        if (active()) changed();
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
