import 'dart:async';

import 'package:clock/clock.dart';
import 'package:flutter/services.dart';

import '../src/rust/api.dart' as frb;
import 'editing_state.dart';

/// A bounded, time-limited presentation. Rust alone parses and generates TOTP.
class EntryTotp {
  const EntryTotp({
    required this.code,
    required this.validUntil,
    required this.sampledAt,
    required this.period,
  });
  final String code;
  final int validUntil, sampledAt, period;
  int remainingAt(int unixSeconds) =>
      (validUntil - unixSeconds).clamp(0, period);
  int get periodStart => validUntil - period;
  bool validAt(int unixSeconds) =>
      unixSeconds >= periodStart && unixSeconds < validUntil;
}

PlatformException _error(frb.BridgeReadError error) => PlatformException(
  code: error.name,
  message: switch (error) {
    frb.BridgeReadError.invalidHandle ||
    frb.BridgeReadError.locked ||
    frb.BridgeReadError.staleEpoch => '密码库已锁定或切换，请重新解锁',
    frb.BridgeReadError.conflict => '条目已改变，请重新选择',
    frb.BridgeReadError.notFound => '条目已不存在，请重新选择',
    frb.BridgeReadError.resourceLimit => '一次性密码内容超出可处理范围',
    _ => '无法读取一次性密码，请重新打开密码库',
  },
);
void _current(bool Function() current) {
  if (!current()) throw _error(frb.BridgeReadError.staleEpoch);
}

class TotpSetupInfo {
  const TotpSetupInfo({
    required this.digits,
    required this.period,
    required this.algorithm,
  });
  final int digits, period;
  final String algorithm;
}

Future<bool> validateTotpUri(String uri) async =>
    await inspectTotpUri(uri) != null;

Future<String?> prepareTotpSetup(String input) async {
  try {
    return await frb.prepareTotpSetup(input: input);
  } on frb.BridgeReadError catch (error) {
    throw _error(error);
  }
}

Future<TotpSetupInfo?> inspectTotpUri(String uri) async {
  try {
    final value = await frb.validateTotpUri(uri: uri);
    if (value == null) return null;
    return TotpSetupInfo(
      digits: value.digits,
      period: value.period,
      algorithm: switch (value.algorithm) {
        frb.BridgeTotpAlgorithm.sha1 => 'SHA-1',
        frb.BridgeTotpAlgorithm.sha256 => 'SHA-256',
        frb.BridgeTotpAlgorithm.sha512 => 'SHA-512',
      },
    );
  } on frb.BridgeReadError catch (error) {
    throw _error(error);
  } on UnimplementedError {
    rethrow;
  } catch (_) {
    throw PlatformException(
      code: 'bridge_unavailable',
      message: '无法检查一次性密码，请重试',
    );
  }
}

Future<EntryTotp?> readEntryTotp(
  BridgeUnlockState session,
  String entryId,
  int expectedRevision, {
  required bool Function() isCurrent,
}) async {
  _current(isCurrent);
  if (expectedRevision < 0) throw _error(frb.BridgeReadError.invalidArgument);
  try {
    final value = await frb.queryEntryTotp(
      hostHandle: BigInt.from(session.host),
      sessionHandle: BigInt.from(session.handle),
      epoch: BigInt.from(session.epoch),
      entryId: entryId,
      expectedRevision: BigInt.from(expectedRevision),
      unixSeconds: null,
    );
    _current(isCurrent);
    if (value == null) return null;
    return EntryTotp(
      code: value.code,
      validUntil: value.validUntil.toInt(),
      sampledAt: value.sampledAt.toInt(),
      period: value.period,
    );
  } on frb.BridgeReadError catch (error) {
    _current(isCurrent);
    throw _error(error);
  } on UnimplementedError {
    rethrow;
  } on PlatformException {
    rethrow;
  } catch (_) {
    throw PlatformException(
      code: 'bridge_unavailable',
      message: '无法读取一次性密码，请重试',
    );
  }
}

typedef TotpCopyResult = frb.BridgeTotpCopyResult;

int totpUnixSeconds() => clock.now().millisecondsSinceEpoch ~/ 1000;

Future<TotpCopyResult> copyEntryTotp(
  BridgeUnlockState session,
  String id,
  int revision, {
  required bool Function() isCurrent,
  required Future<bool> Function(EntryTotp) copy,
}) async {
  Object? transportError;
  StackTrace? transportTrace;
  try {
    final result = await frb.copyEntryTotp(
      hostHandle: BigInt.from(session.host),
      sessionHandle: BigInt.from(session.handle),
      epoch: BigInt.from(session.epoch),
      entryId: id,
      expectedRevision: BigInt.from(revision),
      now: () async =>
          BigInt.from(totpUnixSeconds().clamp(0, 0x7fffffffffffffff)),
      isCurrent: () async => isCurrent(),
      copy: (code) async {
        // The selection or clipboard context can change while Rust's callback
        // is in transit. Never submit it using the replacement context.
        if (!isCurrent()) return false;
        try {
          return await copy(
            EntryTotp(
              code: code.code,
              validUntil: code.validUntil.toInt(),
              sampledAt: code.sampledAt.toInt(),
              period: code.period,
            ),
          );
        } catch (error, trace) {
          transportError = error;
          transportTrace = trace;
          return false;
        }
      },
    );
    if (result == TotpCopyResult.unavailable && transportError != null) {
      Error.throwWithStackTrace(transportError!, transportTrace!);
    }
    return result;
  } on frb.BridgeReadError catch (error) {
    throw _error(error);
  }
}

Timer watchTotp(
  EntryTotp value, {
  required bool Function() isCurrent,
  required void Function(int) onTick,
  required void Function() onExpire,
}) => Timer.periodic(const Duration(seconds: 1), (timer) {
  if (!isCurrent()) {
    timer.cancel();
    return;
  }
  final now = totpUnixSeconds();
  if (value.validAt(now)) {
    onTick(value.remainingAt(now));
  } else {
    timer.cancel();
    onExpire();
  }
});
