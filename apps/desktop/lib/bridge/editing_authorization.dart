import 'package:flutter/services.dart';

import '../src/rust/api.dart' as frb;
import 'editing_state.dart';
import 'session_write_state.dart';

class _AuthorizationCanceled implements Exception {
  const _AuthorizationCanceled();
}

const _platform = MethodChannel('dev.keeplune/core');
const _maxInteger = 0x7fffffffffffffff;
bool _positive(Object? value) =>
    value is int && value > 0 && value <= _maxInteger;
bool _opaque(BigInt value) =>
    value > BigInt.zero && value <= BigInt.from(_maxInteger);
PlatformException _stale() =>
    PlatformException(code: 'core_4', message: '本次授权已失效，请重新打开密码库核对；保留的修改不会被清空');
PlatformException _uncertain() => PlatformException(
  code: 'core_15',
  message: '无法确认本次授权结果，请重新打开密码库核对；保留的修改不会被清空',
);

/// Directory selection and observer ownership stay on macOS. The Rust operation
/// exclusively binds/reconciles the writer, preserving the original revision.
Future<bool> authorizeVaultEditing({
  required String? selection,
  required BridgeUnlockState? session,
  required bool Function() isCurrent,
}) async {
  if (!isCurrent() || selection == null) throw _stale();
  final before = session == null
      ? null
      : await readSessionWriteState(session, isCurrent: isCurrent);
  if (!isCurrent()) throw _stale();
  final scope = await _platform.invokeMapMethod<String, dynamic>(
    'selectVaultWriteScope',
    {
      'selection': selection,
      if (session != null) ...{
        'host': session.host,
        'handle': session.handle,
        'epoch': session.epoch,
      },
    },
  );
  if (scope == null) return false;
  if (session == null) {
    if (!isCurrent() ||
        scope['selection'] != selection ||
        scope['grantOnly'] != true)
      throw _stale();
    return true;
  }
  if (!_positive(scope['registration']))
    throw PlatformException(code: 'core_1', message: '无法确认文件授权，请重新打开密码库');
  final registration = scope['registration'] as int;
  frb.BridgeEditingAuthorization? value;
  bool validReceipt = false, completed = false;
  try {
    if (!isCurrent() ||
        scope['selection'] != selection ||
        scope['host'] != session.host ||
        scope['handle'] != session.handle ||
        scope['epoch'] != session.epoch ||
        !_positive(scope['source']) ||
        scope['ticket'] is! String ||
        (scope['ticket'] as String).isEmpty)
      throw _stale();
    final previousWriter = scope['previousWriter'],
        previousAuthority = scope['previousAuthority'];
    if ((previousWriter != null || previousAuthority != null) &&
        (!_positive(previousWriter) || !_positive(previousAuthority)))
      throw _stale();
    try {
      value = await frb.authorizeVaultEditing(
        hostHandle: BigInt.from(session.host),
        sourceHandle: BigInt.from(scope['source'] as int),
        registration: BigInt.from(registration),
        sessionHandle: BigInt.from(session.handle),
        epoch: BigInt.from(session.epoch),
        expectedRevision: before!.revision,
        previousWriter: previousWriter == null
            ? null
            : BigInt.from(previousWriter as int),
        previousAuthority: previousAuthority == null
            ? null
            : BigInt.from(previousAuthority as int),
      );
      validReceipt =
          value.host == BigInt.from(session.host) &&
          value.source == BigInt.from(scope['source'] as int) &&
          value.sessionHandle == BigInt.from(session.handle) &&
          value.epoch == BigInt.from(session.epoch) &&
          value.registration == BigInt.from(registration) &&
          _opaque(value.writer) &&
          _opaque(value.authority) &&
          value.revision == before.revision &&
          value.savedRevision >= BigInt.zero &&
          value.savedRevision <= value.revision &&
          value.sourceEpoch > BigInt.zero &&
          value.sourceEpoch <= ((BigInt.one << 64) - BigInt.one) &&
          value.reusedWriter == (previousWriter != null) &&
          (previousWriter == null ||
              value.writer == BigInt.from(previousWriter as int));
      if (!validReceipt) throw _uncertain();
      if (!isCurrent()) throw const _AuthorizationCanceled();
      final adopted = await _platform.invokeMethod<bool>(
        'adoptEditingAuthorization',
        {
          'selection': selection,
          'ticket': scope['ticket'],
          'registration': registration,
          'host': session.host,
          'source': scope['source'],
          'handle': session.handle,
          'epoch': session.epoch,
          'writer': value.writer.toInt(),
          'authority': value.authority.toInt(),
          'reusedWriter': value.reusedWriter,
        },
      );
      if (adopted != true || !isCurrent()) throw const _AuthorizationCanceled();
      await frb.confirmEditingAuthorization(
        hostHandle: BigInt.from(session.host),
        sourceHandle: value.source,
        registration: BigInt.from(registration),
        sessionHandle: BigInt.from(session.handle),
        epoch: BigInt.from(session.epoch),
        writer: value.writer,
        authority: value.authority,
      );
      if (!isCurrent()) throw const _AuthorizationCanceled();
      final accepted = await _platform.invokeMethod<bool>(
        'closeEditingAuthorizationScope',
        {'registration': registration, 'complete': true},
      );
      if (accepted != true || !isCurrent())
        throw const _AuthorizationCanceled();
      completed = true;
      return true;
    } on frb.BridgeEditingAuthorizationError catch (error) {
      throw switch (error) {
        frb.BridgeEditingAuthorizationError.invalidArgument =>
          PlatformException(code: 'core_1', message: '文件授权信息无效，请重新打开密码库'),
        frb.BridgeEditingAuthorizationError.invalidHandle ||
        frb.BridgeEditingAuthorizationError.locked ||
        frb.BridgeEditingAuthorizationError.staleEpoch => _stale(),
        frb.BridgeEditingAuthorizationError.conflict => PlatformException(
          code: 'core_10',
          message: '文件或密码库状态已改变，请重新打开核对；保留的修改不会被清空',
        ),
        frb.BridgeEditingAuthorizationError.unsupportedFormat =>
          PlatformException(code: 'core_7', message: '当前密码库不支持安全编辑，请保留原文件'),
        frb.BridgeEditingAuthorizationError.notFound => PlatformException(
          code: 'core_11',
          message: '无法找到原文件，请重新定位密码库或另存保留的修改',
        ),
        frb.BridgeEditingAuthorizationError.resourceLimit => PlatformException(
          code: 'core_9',
          message: '暂时无法处理此次授权，请关闭后重新打开密码库',
        ),
        frb.BridgeEditingAuthorizationError.storageUnavailable =>
          PlatformException(code: 'core_13', message: '无法访问文件，请检查磁盘与文件夹权限后重试'),
        frb.BridgeEditingAuthorizationError.recoveryRequired =>
          PlatformException(
            code: 'core_14',
            message: '需要核对上次保存结果，请重新打开密码库；保留的修改不会被清空',
          ),
        _ => _uncertain(),
      };
    } on _AuthorizationCanceled {
      throw _stale();
    } catch (_) {
      throw _uncertain();
    }
  } finally {
    if (!completed) {
      if (validReceipt && value != null) {
        try {
          await frb.abandonEditingAuthorization(
            hostHandle: BigInt.from(session.host),
            sessionHandle: BigInt.from(session.handle),
            epoch: BigInt.from(session.epoch),
            writer: value.writer,
            authority: value.authority,
            reusedWriter: value.reusedWriter,
          );
        } catch (_) {
          /* Scope-owned pending result also performs exact cleanup. */
        }
      }
      try {
        await _platform.invokeMethod<bool>('closeEditingAuthorizationScope', {
          'registration': registration,
          'complete': false,
        });
      } catch (_) {
        /* Source reset may already have closed the exact selection. */
      }
    }
  }
}
