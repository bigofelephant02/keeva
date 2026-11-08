import 'dart:convert';

import 'package:flutter/services.dart';

import '../platform/contracts.dart' show VaultLocation;
import '../platform/vault_creation_access.dart';
import '../src/rust/api.dart' as frb;
import 'reconcile_output.dart';

const vaultCreatedNotOpenedCode = 'created_not_opened';

PlatformException vaultCreatedNotOpened() => PlatformException(
  code: vaultCreatedNotOpenedCode,
  message: '密码库已创建，但未能打开。请使用“打开密码库”选择它。',
);

const _maximum = 0x7fffffffffffffff;
int _attempt = 0;
bool _positive(Object? value) => value is int && value > 0 && value <= _maximum;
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
bool _basename(Object? value) =>
    value is String &&
    value.isNotEmpty &&
    value != '.' &&
    value != '..' &&
    utf8.encode(value).length <= 255 &&
    !value.contains(RegExp(r'[/\\\x00-\x1f]'));

String _suggestedFilename(String title) {
  final buffer = StringBuffer();
  var bytes = 0;
  for (final rune in title.trim().runes) {
    final character = rune < 32 || rune == 47 || rune == 92
        ? '-'
        : String.fromCharCode(rune);
    final length = utf8.encode(character).length;
    if (bytes + length > 240) break;
    buffer.write(character);
    bytes += length;
  }
  return '${buffer.isEmpty ? '我的密码库' : buffer}.kdbx';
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
    final raw = await _access.renew(
      host: host,
      request: request,
      attempt: _attempt,
    );
    _current();
    if (raw == null) throw PlatformException(code: 'cancelled');
    if (raw['host'] != host ||
        !_positive(raw['registration']) ||
        !_basename(raw['basename']) ||
        raw['selection'] != selection ||
        raw['ticket'] != _attempt)
      throw _stale();
    _registration = raw['registration'] as int;
    // A renewed scope must obtain its own full same-candidate Created proof.
    _phase = frb.BridgeVaultCreationPhase.needsReconciliation;
  }

  Future<VaultLocation> openCreated() async {
    _current();
    if (!created) throw _uncertain();
    final raw = await _access.activate(
      host: host,
      request: request,
      registration: _registration,
      attempt: _attempt,
    );
    // This action deliberately changes the platform source. Main separately
    // checks its operation and permits only this returned selection.
    if (raw == null ||
        raw['selection'] is! String ||
        (raw['selection'] as String).isEmpty ||
        raw['selection'] == selection ||
        raw['name'] is! String ||
        (raw['name'] as String).isEmpty ||
        (raw['readOnlyNotice'] != null && raw['readOnlyNotice'] is! String)) {
      throw vaultCreatedNotOpened();
    }
    return VaultLocation(
      selection: raw['selection'] as String,
      name: raw['name'] as String,
      recovery: 0,
      readOnlyNotice: raw['readOnlyNotice'] as String?,
    );
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    try {
      await frb.cancelVaultCreation(
        hostHandle: BigInt.from(host),
        request: BigInt.from(request),
      );
    } catch (_) {}
    await _end(_access, _attempt);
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

  bool get hasRequest => _request != null;
  bool get created => _request?.created == true;
  bool get selectAnother => _selectAnother;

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
        await request.renewScope();
        _renewScope = false;
      }
      return await request.createAndOpen(canOpen: () => current() && canOpen());
    } on PlatformException catch (failure) {
      if (failure.code == 'core_10' && !created) {
        await _request?.close();
        _request = null;
        _selectAnother = true;
      }
      if (failure.code == 'core_13' || failure.code == 'file_access') {
        _renewScope = true;
      }
      rethrow;
    }
  }

  Future<void> close() async {
    _closed = true;
    final request = _request;
    _request = null;
    await request?.close();
  }
}

Future<void> _end(VaultCreationAccess access, String attempt) async {
  try {
    await access.close(attempt);
  } catch (_) {}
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
    final raw = await access.open(
      selection: selection,
      filename: _suggestedFilename(title),
      host: destinationHost,
      attempt: attempt,
    );
    if (!isCurrent()) throw _stale();
    if (raw == null) return null;
    if (!_positive(raw['host']) ||
        (destinationHost != null && raw['host'] != destinationHost) ||
        !_positive(raw['registration']) ||
        !_basename(raw['basename']) ||
        raw['selection'] != selection ||
        raw['ticket'] != attempt)
      throw _uncertain();
    host = raw['host'] as int;
    final registration = raw['registration'] as int;
    frb.BridgeVaultCreationReceipt value;
    try {
      value = await frb.prepareVaultCreation(
        hostHandle: BigInt.from(host),
        registration: BigInt.from(registration),
        title: title,
        password: password,
      );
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
  } on PlatformException {
    rethrow;
  } catch (_) {
    throw _uncertain();
  } finally {
    if (!transferred) {
      if (host != null && request != null) {
        try {
          await frb.cancelVaultCreation(
            hostHandle: BigInt.from(host),
            request: BigInt.from(request),
          );
        } catch (_) {}
      }
      await _end(access, attempt);
    }
  }
}
