import 'dart:async';

import 'package:flutter/services.dart' show PlatformException;

import '../platform/contracts.dart';
import '../src/rust/api.dart' as handoff;
import 'action_registry.dart';
import 'window_session.dart';

({String? message, bool canReselect})? vaultFileFailureFeedback(
  Object failure,
) {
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

typedef CommitVaultSelection = bool Function({
  void Function()? revokeCapabilities,
});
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

class VaultSelectionFence {
  const VaultSelectionFence._(this.intent, this._current);
  final BigInt intent;
  final bool Function() _current;
  bool call() => _current();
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
    handoff.BridgeRecentSource? Function(T)? recentSource,
    required Future<T> Function(VaultLocation) resolveCreated,
    required Future<bool> Function(bool Function()) prepareReplacement,
    FutureOr<void> Function(T, bool Function(), CommitVaultSelection)? adopt,
    void Function()? revokeSelectionCapabilities,
    required bool Function() canOpen,
    required void Function(Object) onOpenFailure,
    void Function()? onOpeningChanged,
    FutureOr<void> Function()? onSelectionStarted,
    Future<bool> Function(String)? releaseCreation,
    handoff.BridgeDocumentSourceOwner? sourceOwner,
    void Function(String)? onReleaseFailure,
    required void Function(String) onRememberFailure,
  }) => VaultOpenFlow<T>(
    files: files,
    history: history,
    recentSource: recentSource,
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
    releaseCreation: releaseCreation,
    sourceOwner: sourceOwner,
    advanceSelection: session.advanceKeepingWorkspace,
    currentSelection: () => isWindowActive() ? session.selectedSource : null,
    retainedSelection: () =>
        isWindowActive() ? session.retainedSelection : null,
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
    handoff.BridgeRecentSource? Function(T)? recentSource,
    required Future<T> Function(VaultLocation) resolveCreated,
    required Future<bool> Function(bool Function() isCurrent)
    prepareReplacement,
    FutureOr<void> Function(
      T,
      bool Function() isCurrent,
      CommitVaultSelection commit,
    )?
    adopt,
    required PublishVaultSelection publishSelection,
    void Function()? revokeSelectionCapabilities,
    required int Function() windowOperation,
    required bool Function() canOpen,
    required void Function(Object) onOpenFailure,
    void Function()? onOpeningChanged,
    FutureOr<void> Function()? onSelectionStarted,
    Future<bool> Function(String)? releaseCreation,
    handoff.BridgeDocumentSourceOwner? sourceOwner,
    int Function()? advanceSelection,
    required String? Function() currentSelection,
    required String? Function() retainedSelection,
    void Function(String)? onReleased,
    void Function(String)? onReleaseFailure,
    required void Function(String) onRememberFailure,
  }) : _files = files,
       _history = history,
       _recentSource = recentSource,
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
       _releaseCreation = releaseCreation,
       _sourceOwner = sourceOwner,
       _advanceSelection = advanceSelection,
       _currentSelection = currentSelection,
       _retainedSelection = retainedSelection,
       _onReleased = onReleased,
       _onReleaseFailure = onReleaseFailure,
       _onRememberFailure = onRememberFailure;

  final VaultSelectionAccess<T> _files;
  final VaultRecentHistory? _history;
  final handoff.BridgeRecentSource? Function(T)? _recentSource;
  final Future<String?> Function(T)? _selectedFormat;
  final Future<T> Function(VaultLocation) _resolveCreated;
  final Future<bool> Function(bool Function()) _prepareReplacement;
  final FutureOr<void> Function(T, bool Function(), CommitVaultSelection)?
  _adopt;
  final PublishVaultSelection _publishSelection;
  final void Function()? _revokeSelectionCapabilities;
  final int Function() _windowOperation;
  final bool Function() _canOpen;
  final void Function(Object) _onOpenFailure;
  final void Function()? _onOpeningChanged;
  final FutureOr<void> Function()? _onSelectionStarted;
  final Future<bool> Function(String)? _releaseCreation;
  final handoff.BridgeDocumentSourceOwner? _sourceOwner;
  final int Function()? _advanceSelection;
  final String? Function() _currentSelection;
  String? get currentSelection => _currentSelection();
  final String? Function() _retainedSelection;
  final void Function(String)? _onReleased;
  final void Function(String)? _onReleaseFailure;
  final void Function(String) _onRememberFailure;

  late final _retirements =
      _sourceOwner?.selectionRetirements() ??
      handoff.BridgeSelectionRetirements();
  handoff.BridgeCreationForm creationForm() => _retirements.creationForm();

  @override
  String? candidateFileFailure;
  @override
  List<RecentVaultLocation> recentVaults = const [];
  @override
  Set<String> get unavailableRecentVaults =>
      _recentOpenStatus.unavailable().toSet();
  late final _recentOpenStatus = handoff.BridgeRecentOpenState();

  ({String selection, VaultFileReference file})? _currentRecent;

  @override
  Future<void> refreshRecent() => _refreshRecent();

  Future<void> _refreshRecent({BigInt? startup}) async {
    final history = _history;
    if (history == null) return;
    final operation = _windowOperation();
    if (operation < 0) return;
    try {
      List<VaultFileReference>? files;
      Object? failure;
      StackTrace? trace;
      final ticket = await _retirements.refreshRecentList(
        startup: startup,
        read: () async {
          try {
            files = await history.read();
          } catch (error, stack) {
            failure = error;
            trace = stack;
          }
        },
      );
      if (ticket == null || operation != _windowOperation()) return;
      if (failure != null) Error.throwWithStackTrace(failure!, trace!);
      if (files case final values?) {
        final ids = _retirements.publishRecentList(
          ticket: ticket,
          view: _recentOpenStatus,
          references: values
              .map((file) => file.reference)
              .toList(growable: false),
        );
        if (ids != null) _displayRecent(values, ids);
      }
    } on PlatformFailure {
      // History cannot affect the active file or its access.
    }
  }

  void _displayRecent(List<VaultFileReference> files, List<String> ids) {
    recentVaults = List.generate(files.length, (index) {
      final file = files[index];
      final current = _currentRecent;
      final isCurrent =
          current != null &&
          current.selection == _retainedSelection() &&
          file.reference == current.file.reference;
      return (
        id: ids[index],
        filename: file.filename,
        title: file.title,
        directory: file.directory,
        format: file.format,
        current: isCurrent,
        readOnly: isCurrent ? current.file.readOnly : file.readOnly,
      );
    }, growable: false);
    _onOpeningChanged?.call();
  }

  @override
  Future<void> removeRecent(String id) async {
    final history = _history;
    final reference = _recentOpenStatus.reference(id: id);
    if (history == null ||
        reference == null ||
        opening ||
        _windowOperation() < 0)
      return;
    Object? failure;
    StackTrace? trace;
    await _retirements.removeRecentListEntry(
      remove: () async {
        try {
          await history.remove(reference);
        } catch (error, stack) {
          failure = error;
          trace = stack;
        }
      },
    );
    if (failure != null) Error.throwWithStackTrace(failure!, trace!);
    await refreshRecent();
  }

  @override
  Future<bool> requestRecent(String id) => _requestRecent(id);

  Future<bool> _requestRecent(String id, {BigInt? startup}) {
    final reference = _recentOpenStatus.reference(id: id);
    if (reference == null) return Future.value(false);
    return _requestOpen(
      recentId: id,
      startup: startup,
      readLocation: (selection) => _readExisting(
        () => _files.reopen(reference, currentSelection: selection),
      ),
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
  Future<VaultSelectionFence?> prepareSelectionChange({
    required bool Function() isCurrent,
    VaultSelectionFence? resume,
    bool retry = false,
    BigInt? startup,
    Future<T?> Function()? choose,
    FutureOr<void> Function()? onSelectionStarted,
  }) async {
    if (!isCurrent()) return null;
    final intent = _retirements.selectionIntent(
      resume: retry || resume != null,
      previous: resume?.intent,
      startup: startup,
    );
    if (intent == null) return null;
    bool current() =>
        isCurrent() &&
        _retirements.selectionCurrent(intent: intent, startup: startup) &&
        (resume?.call() ?? true);
    (Object, StackTrace)? failure;
    Future<bool> effect(Future<bool> Function() action) async {
      try {
        return await action();
      } catch (error, trace) {
        failure = (error, trace);
        return false;
      }
    }

    final bool ready;
    try {
      bool retained(String id) => _retainedSelection() == id;
      Future<bool> release(String id) =>
          effect(() => _releaseSelection(id, _windowOperation()));
      Future<bool> prepare() => effect(() => _prepareReplacement(current));
      if (choose == null) {
        ready = await _retirements.prepareReplacement(
          intent: intent,
          startup: startup,
          current: current,
          retained: retained,
          release: release,
          prepare: prepare,
        );
      } else {
        T? candidate;
        ready = await _retirements.openReplacement(
          intent: intent,
          startup: startup,
          current: current,
          retained: retained,
          release: release,
          prepare: prepare,
          releaseCreation: (ticket) => effect(() async {
            final release = _releaseCreation;
            if (release == null)
              throw UnimplementedError('Missing creation grant release');
            return release(ticket);
          }),
          choose: () async {
            try {
              if (!current()) return null;
              _selectingIsCurrent = isCurrent;
              await onSelectionStarted?.call();
              if (!current()) return null;
              candidate = await choose();
              return candidate?.selection;
            } catch (error, trace) {
              failure = (error, trace);
              return null;
            }
          },
          adopt: (selection) => effect(() async {
            final value = candidate;
            if (value == null || value.selection != selection) {
              throw StateError('Unexpected selection receipt');
            }
            return adoptSelection(value, isCurrent: current, startup: startup);
          }),
        );
      }
    } on handoff.BridgeReadError catch (issue) {
      if (!current()) return null;
      if (issue == handoff.BridgeReadError.retirementUnconfirmed) {
        throw PlatformFailure(issue.name, '无法完成旧文件授权的清理。');
      }
      if (failure case (final error, final trace))
        Error.throwWithStackTrace(error, trace);
      rethrow;
    }
    if (!current()) return null;
    if (failure case (final error, final trace))
      Error.throwWithStackTrace(error, trace);
    return ready ? VaultSelectionFence._(intent, current) : null;
  }

  Future<bool> open({
    Future<T?> Function(String? currentSelection)? readLocation,
    required bool Function() isCurrent,
    FutureOr<void> Function()? onSelectionStarted,
    BigInt? startup,
  }) async {
    try {
      final opened = await prepareSelectionChange(
        isCurrent: isCurrent,
        startup: startup,
        onSelectionStarted: onSelectionStarted,
        choose: () => readLocation == null
            ? _files.choose(currentSelection: currentSelection)
            : readLocation(currentSelection),
      );
      return opened != null;
    } finally {
      if (identical(_selectingIsCurrent, isCurrent)) _selectingIsCurrent = null;
    }
  }

  Future<bool> adoptSelection(
    T selected, {
    required bool Function() isCurrent,
    bool remember = true,
    bool refreshing = false,
    BigInt? startup,
  }) async {
    final id = selected.selection;
    String? replaced;
    var committed = false;
    // Capture the old grant at the ownership transfer, before notifying
    // listeners that may retire the newly published selection.
    bool commit({void Function()? revokeCapabilities}) {
      if (committed)
        throw StateError('The vault selection has already been committed');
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
      retirements: _retirements,
      selection: id,
      shouldRemember: remember,
      refresh: refreshing,
      retained: _retainedSelection,
      isCurrent: () async => isCurrent(),
      prepare: () => transport(() async {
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
        return handoff.BridgeSourceAdoption(
          committed: committed && failure == null,
          previous: replaced,
        );
      },
      release: (selection) async {
        try {
          return await _releaseSelection(selection, _windowOperation());
        } catch (error, stack) {
          failure ??= error;
          trace ??= stack;
          return false;
        }
      },
      remember: () => transport(
        () => _rememberAdoptedSelection(selected, isCurrent, startup: startup),
      ),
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
    required Future<handoff.BridgeCreatedAuthentication?> Function(
      bool Function() isCurrent,
    )
    afterAdoption,
  }) async {
    final selection = location.selection;
    bool current() =>
        isCurrent() &&
        handoff.createdSelectionCurrent(
          original: originalSelection,
          observed: currentSelection,
          created: selection,
        );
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
      selection: selection,
      retained: () async => retained(),
      selected: () async => _retainedSelection() == selection,
      adopt: () => transport(
        () => reloadAndAdopt(
          selection,
          read: (_) => _resolveCreated(location),
          isCurrent: current,
          ownsSelection: true,
        ),
      ),
      close: () => transport(() async {
        await finishTransfer();
        return true;
      }),
      unlock: () async {
        try {
          return await afterAdoption(retained);
        } catch (error, stack) {
          failure ??= error;
          trace ??= stack;
          return null;
        }
      },
    );
    if (failure != null) Error.throwWithStackTrace(failure!, trace!);
    return adopted;
  }

  Future<void> _rememberAdoptedSelection(
    T selected,
    bool Function() isCurrent, {
    BigInt? startup,
  }) async {
    final id = selected.selection;
    bool current() => isCurrent() && _retainedSelection() == id;
    if (!current()) return;
    try {
      final history = _history;
      if (history == null) return;
      final format = await _selectedFormat?.call(selected);
      if (!current()) return;
      final file = await history.remember(
        selected,
        format: format,
        source: _recentSource?.call(selected),
      );
      if (current()) {
        _currentRecent = (selection: id, file: file);
        await _refreshRecent(startup: startup);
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
      retirements: _retirements,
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
          return await releaseUnretainedSelection(id);
        } catch (error, stack) {
          observe(error, stack);
          return false;
        }
      },
    );
    if (isCurrent() && failure != null) {
      Error.throwWithStackTrace(failure!, trace!);
    }
    return switch (outcome) {
      handoff.BridgeSourceReloadOutcome.adopted => true,
      handoff.BridgeSourceReloadOutcome.notAdopted => false,
      handoff.BridgeSourceReloadOutcome.missingSelection =>
        throw const PlatformFailure.reselectVault('文件位置已失效，请重新选择密码库。'),
      handoff.BridgeSourceReloadOutcome.differentSelection =>
        throw const PlatformFailure.reselectVault('返回的文件与所选密码库不一致，请重新选择。'),
    };
  }

  /// A late result or failed adoption must never close the active selection.
  Future<bool> releaseUnretainedSelection(String id) async {
    final operation = _windowOperation();
    Object? failure;
    StackTrace? stackTrace;
    final released = await _retirements.release(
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
    return released != false;
  }

  Future<bool> _releaseSelection(String id, int operation) async {
    // Check again at the native boundary after the bridge's async dispatch.
    if (_retainedSelection() == id) return false;
    bool current() =>
        _windowOperation() == operation && _retainedSelection() != id;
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
    BigInt? startup,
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
        startup: startup,
        isCurrent: current,
        onSelectionStarted: () async {
          selectionStarted = true;
          if (_advanceSelection != null) operation = _advanceSelection();
          await _onSelectionStarted?.call();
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
          startup: startup != null,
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
    final startup = _retirements.startRestore(window: _windowOperation());
    bool startupIsCurrent() =>
        active() && _retirements.restoreCurrent(ticket: startup);
    bool canRestore() => _retirements.canRestore(
      ticket: startup,
      window: _windowOperation(),
      active: active(),
      retained: _retainedSelection() != null,
      canReopen: canReopen(),
    );
    Object? transportError;
    StackTrace? transportTrace;
    PlatformFailure? preferenceFailure, historyFailure;
    try {
      final result = await _retirements.runRecentStartup(
        startup: startup,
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
            final files =
                await _history?.read() ?? const <VaultFileReference>[];
            if (!canRestore()) return null;
            final ids = _retirements.publishStartupRecentList(
              startup: startup,
              view: _recentOpenStatus,
              references: files
                  .map((file) => file.reference)
                  .toList(growable: false),
            );
            if (ids != null) _displayRecent(files, ids);
            return ids;
          } on PlatformFailure catch (failure) {
            historyFailure = failure;
          } catch (error, trace) {
            transportError = error;
            transportTrace = trace;
          }
          return null;
        },
        reopen: (id) async {
          try {
            return await _requestRecent(id, startup: startup);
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
      if (_retirements.latestRestore(ticket: startup)) {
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
