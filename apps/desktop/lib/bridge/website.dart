import 'dart:convert';

import 'package:flutter/services.dart';

import '../platform/content_actions.dart';
import '../src/rust/api.dart' as frb;
import 'editing_state.dart';

PlatformException _stale() =>
    PlatformException(code: 'website', message: '密码库已锁定或条目已改变，请重新打开条目');

/// A one-use authority reference only. URL content stays between Rust and OS.
Future<int> prepareWebsite(
  BridgeUnlockState session,
  String entryID,
  int revision, {
  required bool Function() isCurrent,
}) async {
  if (!isCurrent()) throw _stale();
  if (entryID.isEmpty ||
      utf8.encode(entryID).length > 256 ||
      entryID.contains('\u0000') ||
      revision < 0 ||
      revision > 0x7fffffffffffffff) {
    throw _stale();
  }
  try {
    final result = await frb.prepareEntryWebsite(
      hostHandle: BigInt.from(session.host),
      sessionHandle: BigInt.from(session.handle),
      epoch: BigInt.from(session.epoch),
      entryId: entryID,
      expectedRevision: BigInt.from(revision),
    );
    if (!isCurrent() ||
        result.epoch != BigInt.from(session.epoch) ||
        result.revision != BigInt.from(revision))
      throw _stale();
    if (result.launchToken <= BigInt.zero ||
        result.launchToken > BigInt.from(0x7fffffffffffffff)) {
      throw StateError('Invalid bounded website authority');
    }
    return result.launchToken.toInt();
  } on frb.BridgeReadError catch (e) {
    if (e == frb.BridgeReadError.resourceLimit) {
      throw PlatformException(
        code: 'website',
        message: '网址内容超出当前处理限制，请缩短网址或稍后重试',
      );
    }
    if (e == frb.BridgeReadError.invalidArgument) {
      throw PlatformException(
        code: 'website',
        message: '仅支持打开不含登录凭据的 http:// 或 https:// 网址',
      );
    }
    if ({
      frb.BridgeReadError.invalidHandle,
      frb.BridgeReadError.locked,
      frb.BridgeReadError.staleEpoch,
      frb.BridgeReadError.conflict,
      frb.BridgeReadError.notFound,
    }.contains(e)) {
      throw _stale();
    }
    throw PlatformException(code: 'website', message: '暂时无法打开网址，请重试');
  } on UnimplementedError {
    rethrow;
  } on PlatformException {
    rethrow;
  } catch (_) {
    throw PlatformException(code: 'website', message: '暂时无法打开网址，请重试');
  }
}

Future<void> openEntryWebsite(
  BridgeUnlockState session,
  String entryID,
  int revision, {
  required EntryWebsiteLauncher launcher,
  required bool Function() isCurrent,
}) async {
  final ticket = await prepareWebsite(
    session,
    entryID,
    revision,
    isCurrent: isCurrent,
  );
  if (!isCurrent()) throw _stale();
  final bool opened;
  try {
    opened = await launcher.open(
      host: session.host,
      handle: session.handle,
      epoch: session.epoch,
      ticket: ticket,
    );
  } on PlatformException catch (error) {
    if (!isCurrent() ||
        const {'website_stale', 'core_2', 'core_3', 'core_4', 'core_10', 'core_11'}
            .contains(error.code)) {
      throw _stale();
    }
    rethrow;
  }
  if (!isCurrent()) throw _stale();
  if (!opened) {
    throw PlatformException(code: 'website', message: '暂时无法打开网址，请重试');
  }
}
