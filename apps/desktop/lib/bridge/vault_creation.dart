import 'package:flutter/services.dart';

import '../platform/contracts.dart' show VaultLocation;
import '../platform/filename_suggestion.dart';
import '../platform/vault_creation_access.dart';
import '../src/rust/api.dart' as frb;
import 'reconcile_output.dart';

export '../platform/vault_creation_access.dart' show vaultCreatedNotOpenedCode;

enum VaultCreationOutcome {
  opened,
  retry,
  retrySameDestination,
  selectAnother,
  openCreated,
  checkDestination;

  bool get keepsDestination => this == retrySameDestination || this == openCreated;
}

VaultCreationOutcome nextVaultCreationOutcome(
  VaultCreationAttempt? attempt, {
  PlatformException? failure,
}) {
  if (failure?.code == vaultCreatedNotOpenedCode ||
      failure?.code == creationRetirementUnconfirmedCode) {
    return VaultCreationOutcome.checkDestination;
  }
  if (attempt?.created == true) return VaultCreationOutcome.openCreated;
  if (attempt?.hasRequest == true) return VaultCreationOutcome.retrySameDestination;
  if (failure?.code == 'core_15') return VaultCreationOutcome.checkDestination;
  if (attempt?.selectAnother == true) return VaultCreationOutcome.selectAnother;
  return VaultCreationOutcome.retry;
}

const vaultCreationUnconfirmedMessage = '无法确认密码库是否已创建，请先检查保存位置。';

PlatformException vaultCreatedNotOpened() => PlatformException(
  code: vaultCreatedNotOpenedCode,
  message: '密码库已创建，但未能打开。请使用“打开密码库”选择它。',
);

const _maximum = 0x7fffffffffffffff;
int _attempt = 0;
PlatformException _stale() =>
    PlatformException(code: 'core_4', message: '创建操作已失效，请重新选择保存位置');
PlatformException _uncertain() =>
    PlatformException(code: 'core_15', message: '暂时无法确认创建结果，请重试。现有文件不会被覆盖。');
PlatformException _failure(frb.BridgeVaultCreationError error) =>
    switch (error) {
      frb.BridgeVaultCreationError.invalidHandle ||
      frb.BridgeVaultCreationError.staleEpoch => _stale(),
      frb.BridgeVaultCreationError.conflict => PlatformException(
        code: 'core_10',
        message: '所选位置已有其他文件，请选择另一个保存位置。',
      ),
      frb.BridgeVaultCreationError.resourceLimit => PlatformException(
        code: 'core_9',
        message: '当前资源不足，无法创建密码库，请稍后重试',
      ),
      frb.BridgeVaultCreationError.storageUnavailable => PlatformException(
        code: 'core_13',
        message: '无法访问保存位置，请检查磁盘和文件权限后重试',
      ),
      frb.BridgeVaultCreationError.recoveryRequired ||
      frb.BridgeVaultCreationError.commitUncertain => _uncertain(),
      frb.BridgeVaultCreationError.invalidArgument => PlatformException(
        code: 'core_1',
        message: '无法创建密码库，请检查名称和主密码后重试',
      ),
      frb.BridgeVaultCreationError.notFound => PlatformException(
        code: 'core_11',
        message: '创建操作已结束，请重新选择保存位置',
      ),
      _ => _uncertain(),
    };

String _suggestedFilename(String title) {
  final name = boundedFilenameSuggestion(
    title.trim(), maxBytes: 240, replacement: 0x2d,
  );
  return '${name.isEmpty ? '我的密码库' : name}.kdbx';
}

/// Owns only a Rust encrypted candidate and the exact platform destination.
/// Passwords and vault titles are never sent through the platform channel.
class VaultCreationRequest {
  VaultCreationRequest._(
    this.host,
    this.request,
    this._registration,
    this._phase,
    this.selection,
    this._attempt,
    this._isCurrent,
    this._access,
  );
  final int host, request;
  int _registration;
  frb.BridgeVaultCreationPhase _phase;
  final String? selection;
  final String _attempt;
  final bool Function() _isCurrent;
  final VaultCreationAccess _access;
  bool _closed = false;
  Future<void>? _closing;
  bool get created => _phase == frb.BridgeVaultCreationPhase.created;
  bool get needsReconciliation =>
      _phase == frb.BridgeVaultCreationPhase.needsReconciliation;
  void _current() {
    if (_closed || !_isCurrent()) throw _stale();
  }

  void _accept(frb.BridgeVaultCreationReceipt value) {
    if (value.host != BigInt.from(host) ||
        value.request != BigInt.from(request) ||
        value.registration != BigInt.from(_registration))
      throw _uncertain();
    _phase = value.phase;
  }

  Future<frb.BridgeVaultCreationPhase> _run(bool reconcile) async {
    _current();
    try {
      final value = await frb.runVaultCreation(
        hostHandle: BigInt.from(host),
        request: BigInt.from(request),
        registration: BigInt.from(_registration),
        reconcile: reconcile,
      );
      _current();
      _accept(value);
      if (_phase == frb.BridgeVaultCreationPhase.needsReconciliation ||
          (!reconcile && _phase != frb.BridgeVaultCreationPhase.created)) {
        throw _uncertain();
      }
      return _phase;
    } on frb.BridgeVaultCreationError catch (error) {
      if (error != frb.BridgeVaultCreationError.invalidHandle &&
          error != frb.BridgeVaultCreationError.staleEpoch) {
        _phase = frb.BridgeVaultCreationPhase.needsReconciliation;
      }
      throw _failure(error);
    } on PlatformException catch (error) {
      if (error.code != 'core_4')
        _phase = frb.BridgeVaultCreationPhase.needsReconciliation;
      rethrow;
    } on UnimplementedError {
      rethrow;
    } catch (_) {
      _phase = frb.BridgeVaultCreationPhase.needsReconciliation;
      throw _uncertain();
    }
  }

  Future<bool> createOrCheck() async {
    _current();
    if (created) return true;
    final phase = await runOutputWithReconciliation(
      run: _run,
      reconcile: needsReconciliation,
      isCurrent: _isCurrent,
    );
    return phase == frb.BridgeVaultCreationPhase.created;
  }

  /// Confirm the write before opening, and leave a retired request unopened.
  Future<VaultLocation?> createAndOpen({
    required bool Function() canOpen,
  }) async {
    final confirmed = await createOrCheck();
    if (!canOpen()) return null;
    if (!confirmed) {
      throw PlatformException(
        code: 'creation_not_written',
        message: '文件尚未创建，可以重试。现有文件不会被覆盖。',
      );
    }
    return openCreated();
  }

  Future<void> renewScope() async {
    _current();
    final VaultCreationScope? scope;
    try {
      scope = await _access.renew(host: host, request: request, attempt: _attempt);
    } on PlatformException catch (failure) {
      if (failure.code != 'core_1') rethrow;
      await close();
      throw _uncertain();
    }
    if (_closed || !_isCurrent()) {
      await close();
      throw _stale();
    }
    if (scope == null) throw PlatformException(code: 'cancelled');
    if (scope.host != host || scope.selection != selection || scope.ticket != _attempt) {
      await close();
      throw _uncertain();
    }
    _registration = scope.registration;
    // A renewed scope must obtain its own full same-candidate Created proof.
    _phase = frb.BridgeVaultCreationPhase.needsReconciliation;
  }

  Future<VaultLocation> openCreated() async {
    _current();
    if (!created) throw _uncertain();
    final VaultLocation location;
    try {
      location = await _access.activate(
        host: host,
        request: request,
        registration: _registration,
        attempt: _attempt,
      );
    } on PlatformException catch (failure) {
      if (failure.code == vaultCreatedNotOpenedCode) throw vaultCreatedNotOpened();
      if (failure.code == 'stale') {
        throw PlatformException(code: failure.code, message: '创建操作已失效，请重试');
      }
      rethrow;
    }
    // This action deliberately changes the platform source. Main separately
    // checks its operation and permits only this returned selection.
    if (location.selection == selection) {
      throw vaultCreatedNotOpened();
    }
    return location;
  }

  Future<void> close() {
    _closed = true;
    return _closing ??= _retireCreation(_access, _attempt, host: host, request: request);
  }
}

/// Keeps retries on the same Rust candidate and the same selected destination.
class VaultCreationAttempt {
  VaultCreationAttempt({
    required this.access,
    required this.selection,
    required this.isCurrent,
    this.destinationHost,
  });

  final VaultCreationAccess access;
  final String? selection;
  final int? destinationHost;
  final bool Function() isCurrent;

  VaultCreationRequest? _request;
  bool _renewScope = false;
  bool _selectAnother = false;
  bool _closed = false;
  Future<void>? _closing;

  bool get hasRequest => _request != null;
  bool get created => _request?.created == true;
  bool get selectAnother => _selectAnother;

  Future<({
    VaultLocation? location,
    VaultCreationOutcome outcome,
    String? message,
  })> submit({
    required String title,
    required String password,
    required bool Function() canOpen,
  }) async {
    try {
      final location = await run(
        title: title.trim(),
        password: password,
        canOpen: canOpen,
      );
      return (
        location: location,
        outcome: location == null
            ? nextVaultCreationOutcome(this)
            : VaultCreationOutcome.opened,
        message: null,
      );
    } on PlatformException catch (failure) {
      return (
        location: null,
        outcome: nextVaultCreationOutcome(this, failure: failure),
        message: failure.code == 'cancelled'
            ? null
            : failure.message ?? '无法创建密码库，请重试。',
      );
    }
  }

  Future<VaultLocation?> run({
    required String title,
    required String password,
    required bool Function() canOpen,
  }) async {
    bool current() => !_closed && isCurrent();
    if (!current()) return null;
    try {
      if (_request == null) {
        final prepared = await prepareVaultCreation(
          access: access,
          selection: selection,
          destinationHost: destinationHost,
          title: title,
          password: password,
          isCurrent: current,
        );
        if (!current()) {
          await prepared?.close();
          return null;
        }
        _request = prepared;
      }
      final request = _request;
      if (!current() || !canOpen() || request == null) return null;
      if (_renewScope) {
        try {
          await request.renewScope();
          _renewScope = false;
        } finally {
          if (request._closed && identical(_request, request)) {
            _request = null;
            _renewScope = false;
          }
        }
      }
      return await request.createAndOpen(canOpen: () => current() && canOpen());
    } on PlatformException catch (failure) {
      if (failure.code == 'core_10' && !created) {
        final rejected = _request;
        _request = null;
        await rejected?.close();
        _selectAnother = true;
      }
      if (failure.code == 'core_13' || failure.code == 'file_access') {
        _renewScope = true;
      }
      if (failure.code == 'core_15' &&
          nextVaultCreationOutcome(this, failure: failure) ==
              VaultCreationOutcome.checkDestination) {
        throw PlatformException(
          code: failure.code,
          message: vaultCreationUnconfirmedMessage,
          details: failure.details,
        );
      }
      rethrow;
    }
  }

  Future<void> close() {
    _closed = true;
    return _closing ??= _closeRequest();
  }

  Future<void> _closeRequest() async {
    final request = _request;
    _request = null;
    await request?.close();
  }
}

PlatformException _retirementUnconfirmed() => PlatformException(
  code: creationRetirementUnconfirmedCode,
  message: '无法确认创建操作已取消，请先检查保存位置。',
);

Future<void> _retireCreation(
  VaultCreationAccess access,
  String attempt, {
  required int? host,
  required int? request,
}) async {
  try {
    if (host != null && request != null) {
      await frb.cancelVaultCreation(
        hostHandle: BigInt.from(host),
        request: BigInt.from(request),
      );
    }
  } on frb.BridgeVaultCreationError catch (failure) {
    // The matching platform scope may already have withdrawn the request.
    if (failure != frb.BridgeVaultCreationError.invalidHandle) {
      throw _retirementUnconfirmed();
    }
  } on Exception {
    throw _retirementUnconfirmed();
  } finally {
    // The caller knows the attempt even when the grant reply was lost.
    try {
      await access.close(attempt);
    } on Exception {
      throw _retirementUnconfirmed();
    }
  }
}

Future<VaultCreationRequest?> prepareVaultCreation({
  required VaultCreationAccess access,
  int? destinationHost,
  required String? selection,
  required String title,
  required String password,
  required bool Function() isCurrent,
}) async {
  if (!isCurrent() ||
      _attempt == _maximum ||
      (selection != null && (selection.isEmpty || selection.length > 128))) {
    throw _stale();
  }
  final attempt = 'vault-creation-${++_attempt}';
  int? host, request;
  var transferred = false;
  try {
    final scope = await access.open(
      selection: selection,
      filename: _suggestedFilename(title),
      host: destinationHost,
      attempt: attempt,
    );
    if (!isCurrent()) throw _stale();
    if (scope == null) return null;
    if ((destinationHost != null && scope.host != destinationHost) ||
        scope.selection != selection ||
        scope.ticket != attempt) {
      throw _uncertain();
    }
    host = scope.host;
    final registration = scope.registration;
    frb.BridgeVaultCreationReceipt value;
    try {
      value = await frb.prepareVaultCreation(
        hostHandle: BigInt.from(host),
        registration: BigInt.from(registration),
        title: title,
        password: password,
      );
    } on UnimplementedError {
      rethrow;
    } catch (original) {
      if (!isCurrent()) throw _stale();
      if (original == frb.BridgeVaultCreationError.invalidHandle ||
          original == frb.BridgeVaultCreationError.staleEpoch) {
        throw _failure(original as frb.BridgeVaultCreationError);
      }
      // Recover only this registration's existing candidate after a lost reply;
      // never repeat KDF/preparation or select a different destination here.
      try {
        value = await frb.queryVaultCreation(
          hostHandle: BigInt.from(host),
          registration: BigInt.from(registration),
        );
      } on UnimplementedError {
        rethrow;
      } catch (_) {
        if (original is frb.BridgeVaultCreationError) throw _failure(original);
        throw _uncertain();
      }
    }
    if (value.host != BigInt.from(host) ||
        value.registration != BigInt.from(registration) ||
        value.request <= BigInt.zero ||
        value.request > BigInt.from(_maximum)) {
      throw _uncertain();
    }
    request = value.request.toInt();
    if (!isCurrent()) throw _stale();
    transferred = true;
    return VaultCreationRequest._(
      host,
      request,
      registration,
      value.phase,
      selection,
      attempt,
      isCurrent,
      access,
    );
  } on UnimplementedError {
    rethrow;
  } on PlatformException {
    rethrow;
  } catch (_) {
    throw _uncertain();
  } finally {
    if (!transferred) {
      await _retireCreation(access, attempt, host: host, request: request);
    }
  }
}
