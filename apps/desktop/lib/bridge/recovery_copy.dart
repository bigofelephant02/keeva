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

/// Fresh authentication goes directly to Rust. Native receives only exact
/// capability/opaque-owner metadata; its saved C observation pins the UI choice.
Future<bool> prepareSelectedRecoveryCopy({
  required MethodChannel channel,
  required String selection,
  required String confirmationTicket,
  required String password,
  required bool Function() isCurrent,
}) async {
  if (!isCurrent() ||
      selection.isEmpty ||
      confirmationTicket.isEmpty ||
      confirmationTicket.length > 80 ||
      _attempt == _maximum)
    throw _stale();
  final attempt = '$confirmationTicket-${++_attempt}';
  int? host, source, registration, request;
  var transferred = false;
  try {
    final raw = await channel.invokeMapMethod<String, dynamic>(
      'prepareRecoveryCopyScope',
      {
        'selection': selection,
        'ticket': confirmationTicket,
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
    return true;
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
