import 'package:flutter/services.dart';

import '../src/rust/api.dart' as frb;

const _maximum = 0x7fffffffffffffff;
int _attempt = 0;
bool _positive(Object? value) => value is int && value > 0 && value <= _maximum;
bool _unsigned(Object? value) =>
    value is int && value >= 0 && value <= _maximum;
PlatformException _stale() =>
    PlatformException(code: 'core_4', message: '恢复选择已失效，请重新打开密码库后重试');
PlatformException _invalid() =>
    PlatformException(code: 'recovery_copy', message: '无法确认恢复副本，请重新检查保留的修改');
PlatformException _failure(frb.BridgeRecoveryCopyError error) =>
    switch (error) {
      frb.BridgeRecoveryCopyError.invalidCredentials => PlatformException(
        code: 'core_5',
        message: '无法用该主密码验证保留的修改，请使用最后一次设置的主密码',
      ),
      frb.BridgeRecoveryCopyError.invalidDatabase => PlatformException(
        code: 'core_6',
        message: '保留的修改损坏或格式无效，请保留文件并使用兼容客户端检查',
      ),
      frb.BridgeRecoveryCopyError.unsupportedFormat => PlatformException(
        code: 'core_7',
        message: '暂不支持将这份修改保存为副本',
      ),
      frb.BridgeRecoveryCopyError.conflict => PlatformException(
        code: 'core_10',
        message: '恢复记录或密码库状态已改变，请重新检查后再确认',
      ),
      frb.BridgeRecoveryCopyError.storageUnavailable => PlatformException(
        code: 'core_13',
        message: '无法读取保留的修改，请检查本机存储空间与权限',
      ),
      frb.BridgeRecoveryCopyError.recoveryRequired => PlatformException(
        code: 'core_14',
        message: '发现未完成的文件操作，请重新打开并恢复',
      ),
      frb.BridgeRecoveryCopyError.commitUncertain => PlatformException(
        code: 'core_15',
        message: '恢复文件操作尚未确认，请重新打开后检查',
      ),
      frb.BridgeRecoveryCopyError.resourceLimit => PlatformException(
        code: 'core_9',
        message: '当前操作超过资源限制，请稍后重试',
      ),
      frb.BridgeRecoveryCopyError.notFound => PlatformException(
        code: 'core_11',
        message: '未找到保留的修改，请重新打开密码库检查',
      ),
      frb.BridgeRecoveryCopyError.invalidHandle ||
      frb.BridgeRecoveryCopyError.locked ||
      frb.BridgeRecoveryCopyError.staleEpoch => _stale(),
      _ => _invalid(),
    };

PlatformException _pending() => PlatformException(
  code: 'save_as_pending',
  message: '另存结果尚未确认，请检查同一位置的文件；原文件不会被覆盖。',
);

class _OutputScope {
  const _OutputScope(this.registration, this.ticket);
  final int registration;
  final String ticket;
}

/// Resource owner and presentation receipt only. Rust owns the authenticated
/// draft, destination identity, write/reconcile rules and completion state.
class RecoveryCopyRequest {
  RecoveryCopyRequest._(
    this.channel,
    this.host,
    this.source,
    this.request,
    this.revision,
    this.selection,
    this._isCurrent,
  );
  final MethodChannel channel;
  final int host, source, request;
  final BigInt revision;
  final String selection;
  final bool Function() _isCurrent;
  _OutputScope? _scope;
  bool _closed = false, _copyAvailable = false;
  bool get copyAvailable => _copyAvailable;
  void _current() {
    if (_closed || !_isCurrent()) throw _stale();
  }

  _OutputScope _parseOutput(Map<String, dynamic> raw, {String? ticket}) {
    final key = raw['ticket'], registration = raw['registration'];
    if (raw['host'] != host ||
        raw['source'] != source ||
        raw['request'] != request ||
        raw['selection'] != selection ||
        raw['handle'] != 0 ||
        raw['epoch'] != 0 ||
        !_positive(registration) ||
        key is! String ||
        key.isEmpty ||
        key.length > 128 ||
        (ticket != null && key != ticket))
      throw _stale();
    return _OutputScope(registration as int, key);
  }

  Future<bool> selectDestination() async {
    _current();
    if (_scope != null) throw _invalid();
    final raw = await channel.invokeMapMethod<String, dynamic>(
      'prepareRecoveryCopyOutputScope',
      {'host': host, 'selection': selection, 'request': request},
    );
    _current();
    if (raw == null) return false;
    _scope = _parseOutput(raw);
    return true;
  }

  Future<bool> selectCheckScope() async {
    _current();
    final scope = _scope;
    if (scope == null) throw _invalid();
    Map<String, dynamic>? raw;
    try {
      raw = await channel.invokeMapMethod<String, dynamic>(
        'prepareRecoveryCopyCheckScope',
        {'ticket': scope.ticket, 'request': request},
      );
    } catch (_) {
      throw _pending();
    }
    _current();
    if (raw == null) return false;
    _scope = _parseOutput(raw, ticket: scope.ticket);
    return true;
  }

  Future<frb.BridgeRecoveryCopyOutcome> run({required bool reconcile}) async {
    _current();
    final scope = _scope;
    if (scope == null) throw _invalid();
    frb.BridgeRecoveryCopyResult value;
    try {
      value = await frb.runRecoveryCopy(
        hostHandle: BigInt.from(host),
        sourceHandle: BigInt.from(source),
        request: BigInt.from(request),
        registration: BigInt.from(scope.registration),
        expectedRevision: revision,
        reconcile: reconcile,
      );
    } on frb.BridgeRecoveryCopyError catch (error) {
      if ([
        frb.BridgeRecoveryCopyError.invalidHandle,
        frb.BridgeRecoveryCopyError.locked,
        frb.BridgeRecoveryCopyError.staleEpoch,
      ].contains(error))
        throw _stale();
      throw _pending();
    } catch (_) {
      throw _pending();
    }
    _current();
    if (value.host != BigInt.from(host) ||
        value.source != BigInt.from(source) ||
        value.request != BigInt.from(request) ||
        value.registration != BigInt.from(scope.registration) ||
        value.revision != revision ||
        (!reconcile && value.outcome != frb.BridgeRecoveryCopyOutcome.created))
      throw _pending();
    return value.outcome;
  }

  Future<void> finish({required void Function() onClosing}) async {
    _current();
    final scope = _scope;
    if (scope == null) throw _invalid();
    try {
      final raw = await channel.invokeMapMethod<String, dynamic>(
        'prepareRecoveryCopyCompletion',
        {'ticket': scope.ticket, 'request': request},
      );
      _current();
      if (raw == null) throw _pending();
      final completion = _parseOutput(raw, ticket: scope.ticket);
      _copyAvailable = true;
      final hidden = await channel.invokeMethod<bool>(
        'hideRecoveryCopyPresentation',
        {'ticket': scope.ticket, 'request': request},
      );
      if (hidden != true) throw _stale();
      _current();
      onClosing();
      final value = await frb.finishRecoveryCopy(
        hostHandle: BigInt.from(host),
        sourceHandle: BigInt.from(source),
        request: BigInt.from(request),
        registration: BigInt.from(completion.registration),
        expectedRevision: revision,
      );
      _current();
      if (value.host != BigInt.from(host) ||
          value.source != BigInt.from(source) ||
          value.request != BigInt.from(request) ||
          value.registration != BigInt.from(completion.registration) ||
          value.revision != revision)
        throw _pending();
    } on frb.BridgeRecoveryCopyError catch (error) {
      if ({
        frb.BridgeRecoveryCopyError.invalidHandle,
        frb.BridgeRecoveryCopyError.locked,
        frb.BridgeRecoveryCopyError.staleEpoch,
      }.contains(error))
        throw _stale();
      throw _pending();
    } on PlatformException catch (error) {
      if ({
        'stale',
        'closed',
        'locked',
        'core_2',
        'core_3',
        'core_4',
      }.contains(error.code)) {
        throw _stale();
      }
      rethrow;
    } catch (_) {
      throw _pending();
    }
  }

  Future<Map<String, dynamic>> openSavedCopy() async {
    _current();
    final scope = _scope;
    if (!_copyAvailable || scope == null) throw _stale();
    final raw = await channel.invokeMapMethod<String, dynamic>(
      'openRecoveryCopy',
      {'ticket': scope.ticket, 'request': request},
    );
    // Opening deliberately retires the old source. Main validates its separate
    // operation stamp and permits only the old or returned new selection.
    if (raw == null ||
        raw['selection'] is! String ||
        (raw['selection'] as String).isEmpty ||
        raw['selection'] == selection ||
        raw['name'] is! String ||
        (raw['name'] as String).isEmpty)
      throw PlatformException(
        code: 'saved_not_opened',
        message: '副本已写入，但未能打开。请重新选择副本打开。',
      );
    return raw;
  }

  Future<void> close() async {
    if (_closed) return;
    _closed = true;
    try {
      await frb.cancelRecoveryCopy(
        hostHandle: BigInt.from(host),
        request: BigInt.from(request),
      );
    } catch (_) {}
    try {
      await channel.invokeMethod<bool>('endRecoveryCopySelection', {
        'request': request,
        if (_scope != null) 'ticket': _scope!.ticket,
      });
    } catch (_) {}
  }
}

/// Fresh authentication goes directly to Rust. Native receives only exact
/// capability/opaque-owner metadata; Rust’s opaque confirmation pins the UI choice.
Future<RecoveryCopyRequest> prepareSelectedRecoveryCopy({
  required MethodChannel channel,
  required String selection,
  required int confirmationTicket,
  required String password,
  required bool Function() isCurrent,
}) async {
  if (!isCurrent() ||
      selection.isEmpty ||
      !_positive(confirmationTicket) ||
      _attempt == _maximum)
    throw _stale();
  final attempt = 'recovery-copy-${++_attempt}';
  int? host, source, registration, request;
  var transferred = false;
  try {
    final raw = await channel.invokeMapMethod<String, dynamic>(
      'prepareRecoveryCopyScope',
      {
        'selection': selection,
        'confirmation': confirmationTicket,
        'attempt': attempt,
      },
    );
    if (!isCurrent()) throw _stale();
    if (raw == null ||
        !_positive(raw['host']) ||
        !_unsigned(raw['source']) ||
        !_positive(raw['registration']) ||
        raw['selection'] != selection ||
        raw['ticket'] != attempt)
      throw _invalid();
    host = raw['host'] as int;
    source = raw['source'] as int;
    registration = raw['registration'] as int;
    frb.BridgeRecoveryCopyReceipt value;
    try {
      value = await frb.prepareRecoveryCopy(
        hostHandle: BigInt.from(host),
        sourceHandle: BigInt.from(source),
        registration: BigInt.from(registration),
        password: password,
      );
    } on frb.BridgeRecoveryCopyError catch (error) {
      throw _failure(error);
    } catch (_) {
      throw _invalid();
    }
    if (value.host != BigInt.from(host) ||
        value.source != BigInt.from(source) ||
        value.registration != BigInt.from(registration) ||
        value.request <= BigInt.zero ||
        value.request > BigInt.from(_maximum) ||
        value.revision < BigInt.zero ||
        value.revision > BigInt.from(_maximum))
      throw _invalid();
    request = value.request.toInt();
    if (!isCurrent()) throw _stale();
    final adopted = await channel.invokeMethod<bool>(
      'adoptRecoveryCopyRequest',
      {
        'host': host,
        'source': source,
        'registration': registration,
        'request': request,
        'ticket': attempt,
      },
    );
    if (adopted != true || !isCurrent()) throw _stale();
    try {
      await frb.confirmRecoveryCopy(
        hostHandle: BigInt.from(host),
        sourceHandle: BigInt.from(source),
        registration: BigInt.from(registration),
        request: BigInt.from(request),
      );
    } on frb.BridgeRecoveryCopyError catch (error) {
      throw _failure(error);
    } catch (_) {
      throw _invalid();
    }
    if (!isCurrent()) throw _stale();
    transferred = true;
    return RecoveryCopyRequest._(
      channel,
      host,
      source,
      request,
      value.revision,
      selection,
      isCurrent,
    );
  } on PlatformException {
    rethrow;
  } catch (_) {
    throw _invalid();
  } finally {
    if (!transferred && host != null && request != null) {
      try {
        await frb.cancelRecoveryCopy(
          hostHandle: BigInt.from(host),
          request: BigInt.from(request),
        );
      } catch (_) {
        /* Exact Native opaque owner provides independent cleanup. */
      }
    }
    try {
      await channel.invokeMethod<bool>('endRecoveryCopyAuthentication', {
        'ticket': attempt,
        if (!transferred && request != null) 'abandonRequest': request,
      });
    } catch (_) {
      /* Lock/source reset can already retire this exact attempt. */
    }
  }
}
