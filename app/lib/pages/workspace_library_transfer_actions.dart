import 'dart:async';

import 'package:flutter/foundation.dart' show ChangeNotifier, VoidCallback;

import '../host/effect_host.dart';
import '../src/rust/api/session_views.dart';
import '../src/rust/api/ui.dart';
import '../src/rust/api/workspace_transfer.dart';
import '../ui/ui.dart';
import 'workspace_library_transfer_feedback.dart';

enum TransferImportOp {
  pickFile,
  pickKeyFile,
  clearKeyFile,
  unlockKdbx,
  cancel,
}

class WorkspaceTransferController extends ChangeNotifier {
  WorkspaceTransferController({
    required this.host,
    required this._session,
    required this._writable,
    required this._hasSaveBlock,
    required this.onRefresh,
    required this.onToast,
    this.onBusyChanged,
    this.onFocusPick,
    this.onFocusPassword,
    this.onClearPassword,
  }) {
    _events = host.events.listen(_onHostEvent);
    _changes = host.changes.listen((_) => refreshStatus());
    _status = _readStatus(_session);
    _syncPhaseCaches(_status?.importPhase);
  }

  final EffectHost host;
  final VoidCallback onRefresh;
  final void Function(String message, KToastTone tone) onToast;
  final void Function(bool busy)? onBusyChanged;
  final VoidCallback? onFocusPick;
  final VoidCallback? onFocusPassword;
  final VoidCallback? onClearPassword;

  late final StreamSubscription<EventView> _events;
  late final StreamSubscription<void> _changes;

  String _session;
  bool _writable;
  bool _hasSaveBlock;
  TransferStatusView? _status;
  ImportPhaseView_Ready? _lastReady;
  bool _revealKdbxPassword = false;
  bool _credentialErrorCleared = false;
  String? _localCredentialError;
  TransferImportOp? _activeImportOp;
  bool _committing = false;
  ExportFormatView? _exportingFormat;
  bool _reportedBusy = false;
  bool _disposed = false;

  String get session => _session;
  TransferStatusView? get status => _status;
  ImportPhaseView_Ready? get lastReady => _lastReady;
  bool get revealKdbxPassword => _revealKdbxPassword;
  TransferImportOp? get activeImportOp => _activeImportOp;
  bool get committing => _committing;
  ExportFormatView? get exportingFormat => _exportingFormat;

  bool get _inFlightImport => switch (_status?.importPhase) {
    ImportPhaseView_Choosing() ||
    ImportPhaseView_Reading() ||
    ImportPhaseView_Saving() => true,
    _ => false,
  };

  bool get isBusy =>
      _activeImportOp != null ||
      _committing ||
      _exportingFormat != null ||
      _inFlightImport ||
      (_status?.exportBusy ?? false);

  bool get canExport => (_status?.canExport ?? true) && !isBusy;
  bool get canImport =>
      (_status?.canImport ?? (_writable && !_hasSaveBlock)) && !isBusy;

  void syncInitialBusy() {
    if (!_disposed) _syncBusy();
  }

  void updateContext({
    required String session,
    required bool writable,
    required bool hasSaveBlock,
  }) {
    final sessionChanged = _session != session;
    final previousSession = _session;
    final previousPhase = _status?.importPhase;
    _session = session;
    _writable = writable;
    _hasSaveBlock = hasSaveBlock;
    if (sessionChanged) {
      bestEffortCancelImport(host, previousSession, previousPhase);
      onClearPassword?.call();
      _revealKdbxPassword = false;
      _localCredentialError = null;
      _credentialErrorCleared = false;
      _lastReady = null;
      _activeImportOp = null;
      _committing = false;
      _exportingFormat = null;
      _status = _readStatus(session);
      _syncPhaseCaches(_status?.importPhase);
      notifyListeners();
      return;
    }
    refreshStatus();
  }

  void toggleRevealKdbxPassword() {
    _revealKdbxPassword = !_revealKdbxPassword;
    notifyListeners();
  }

  void onPasswordEdited() {
    if (_localCredentialError != null || !_credentialErrorCleared) {
      _localCredentialError = null;
      _credentialErrorCleared = true;
      notifyListeners();
    }
  }

  (String?, bool) resolveCredentialsError() {
    if (_localCredentialError != null) return (_localCredentialError, true);
    if (_credentialErrorCleared) return (null, false);
    if (_status?.importPhase case ImportPhaseView_NeedsCredentials(:final error)
        when error != null) {
      final isPassword = switch (error) {
        TransferFailureView_Transfer(field0: TransferErrorView.wrongPassword) =>
          true,
        _ => false,
      };
      return (transferFailureText(error), isPassword);
    }
    return (null, false);
  }

  TransferStatusView? _readStatus(String session) {
    try {
      return workspaceTransferStatus(session: session);
    } on TransferApiErrorView {
      return null;
    }
  }

  void _syncPhaseCaches(ImportPhaseView? phase) {
    if (phase case final ImportPhaseView_Ready ready) {
      _lastReady = ready;
    } else if (phase is! ImportPhaseView_Saving) {
      _lastReady = null;
    }
    if (phase is! ImportPhaseView_NeedsCredentials) {
      onClearPassword?.call();
      _revealKdbxPassword = false;
      _localCredentialError = null;
      _credentialErrorCleared = false;
    }
  }

  void refreshStatus() {
    if (_disposed) return;
    final next = _readStatus(_session);
    if (next == null) return;
    _status = next;
    _syncPhaseCaches(next.importPhase);
    notifyListeners();
    _syncBusy();
  }

  void _syncBusy() {
    final busy = isBusy;
    if (busy == _reportedBusy) return;
    _reportedBusy = busy;
    onBusyChanged?.call(busy);
  }

  void _onHostEvent(EventView event) {
    if (_disposed) return;
    switch (event) {
      case EventView_ImportChanged() ||
          EventView_ImportFailed() ||
          EventView_VaultExported() ||
          EventView_VaultExportFailed() ||
          EventView_Save():
        refreshStatus();
      default:
        break;
    }
  }

  Future<void> _runImportStep(
    TransferImportOp op,
    FutureOr<CommandResultView> Function(String session) invoke, {
    bool clearCredentialError = false,
    bool inlineWrongPassword = false,
    VoidCallback? onSuccess,
  }) async {
    final session = _session;
    _activeImportOp = op;
    if (clearCredentialError) {
      _localCredentialError = null;
      _credentialErrorCleared = false;
    }
    notifyListeners();
    _syncBusy();
    await runGuardedTransferOp(
      isActive: () => !_disposed && _session == session,
      refreshStatus: refreshStatus,
      run: () async {
        final events = await host.run(invoke(session));
        if (_disposed || _session != session) return;
        refreshStatus();
        for (final event in events) {
          if (event case EventView_ImportFailed(:final error)) {
            final shownInline =
                _status?.importPhase is ImportPhaseView_NeedsCredentials &&
                resolveCredentialsError().$1 != null;
            if (!shownInline) {
              onToast(transferFailureText(error), KToastTone.error);
            }
            break;
          }
        }
        onSuccess?.call();
      },
      onApiError: (error) {
        if (inlineWrongPassword &&
            error == TransferApiErrorView.wrongPassword) {
          _localCredentialError = transferApiErrorText(error);
          notifyListeners();
          onFocusPassword?.call();
        } else {
          onToast(transferApiErrorText(error), KToastTone.error);
        }
      },
      onUnexpectedError: (msg) => onToast(msg, KToastTone.error),
      onFinally: () {
        _activeImportOp = null;
        notifyListeners();
        _syncBusy();
      },
    );
  }

  Future<void> pickImportFile() async {
    if (isBusy || (_status != null && !_status!.canImport)) return;
    await _runImportStep(
      TransferImportOp.pickFile,
      (s) => workspaceImportPickFile(session: s),
      onSuccess: () {
        if (_status?.importPhase is ImportPhaseView_NeedsCredentials) {
          onFocusPassword?.call();
        }
      },
    );
  }

  Future<void> pickKeyFile() async {
    if (isBusy || !_writable || _hasSaveBlock) return;
    await _runImportStep(
      TransferImportOp.pickKeyFile,
      (s) => workspaceImportPickKeyFile(session: s),
      clearCredentialError: true,
    );
  }

  Future<void> clearKeyFile() async {
    if (isBusy || !_writable || _hasSaveBlock) return;
    await _runImportStep(
      TransferImportOp.clearKeyFile,
      (s) => workspaceImportClearKeyFile(session: s),
      clearCredentialError: true,
    );
  }

  Future<void> unlockKdbx(String password) async {
    if (isBusy || !_writable || _hasSaveBlock) return;
    await _runImportStep(
      TransferImportOp.unlockKdbx,
      (s) => workspaceImportUnlockKdbx(session: s, password: password),
      clearCredentialError: true,
      inlineWrongPassword: true,
      onSuccess: () {
        if (_status?.importPhase
            case ImportPhaseView_NeedsCredentials(:final error)
            when error != null) {
          onFocusPassword?.call();
        }
      },
    );
  }

  Future<void> cancelImport() async {
    if (isBusy) return;
    await _runImportStep(
      TransferImportOp.cancel,
      (s) => workspaceImportCancel(session: s),
      clearCredentialError: true,
      onSuccess: () {
        onClearPassword?.call();
        _revealKdbxPassword = false;
        _lastReady = null;
        notifyListeners();
        onFocusPick?.call();
      },
    );
  }

  Future<void> confirmImport() async {
    if (isBusy || !_writable || _hasSaveBlock) return;
    final session = _session;
    _committing = true;
    notifyListeners();
    _syncBusy();
    await runGuardedTransferOp(
      isActive: () => !_disposed && _session == session,
      refreshStatus: refreshStatus,
      run: () async {
        final outcome = await commitVaultImport(host: host, session: session);
        if (_disposed || _session != session) return;
        if (outcome.saved) _lastReady = null;
        refreshStatus();
        if (outcome.saved) await host.notifyChanged();
        if (_disposed || _session != session) return;
        onRefresh();
        if (outcome.successToast case final msg?) {
          onToast(msg, KToastTone.success);
        } else if (outcome.errorToast case final msg?) {
          onToast(msg, KToastTone.error);
        }
      },
      onApiError: (error) {
        onRefresh();
        onToast(transferApiErrorText(error), KToastTone.error);
      },
      onUnexpectedError: (msg) {
        onRefresh();
        onToast(msg, KToastTone.error);
      },
      onFinally: () {
        _committing = false;
        notifyListeners();
        _syncBusy();
      },
    );
  }

  Future<void> executeExport(
    ExportFormatView format,
    CommandResultView Function(String session) invoke,
  ) async {
    final session = _session;
    _exportingFormat = format;
    notifyListeners();
    _syncBusy();
    await runGuardedTransferOp(
      isActive: () => !_disposed && _session == session,
      refreshStatus: refreshStatus,
      run: () async {
        final events = await host.run(invoke(session));
        if (_disposed || _session != session) return;
        final outcome = resolveExportEvents(events);
        if (outcome.successToast case final msg?) {
          onToast(msg, KToastTone.success);
        } else if (outcome.errorToast case final msg?) {
          onToast(msg, KToastTone.error);
        }
      },
      onApiError: (error) =>
          onToast(transferApiErrorText(error), KToastTone.error),
      onUnexpectedError: (msg) => onToast(msg, KToastTone.error),
      onFinally: () {
        _exportingFormat = null;
        refreshStatus();
        notifyListeners();
        _syncBusy();
      },
    );
  }

  @override
  void dispose() {
    _disposed = true;
    bestEffortCancelImport(host, _session, _status?.importPhase);
    unawaited(_events.cancel());
    unawaited(_changes.cancel());
    super.dispose();
  }
}
