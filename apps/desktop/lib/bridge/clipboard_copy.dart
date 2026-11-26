import 'dart:async';

import '../src/rust/api.dart' as core;
import 'editing_state.dart';

core.BridgeEditingSessionIdentity clipboardSession(BridgeUnlockState session) =>
    core.BridgeEditingSessionIdentity(
      host: BigInt.from(session.host),
      session: BigInt.from(session.handle),
      epoch: BigInt.from(session.epoch),
    );

Future<bool> runClipboardCopy(
  bool Function() isCurrent,
  Future<bool> Function(String) write,
  Future<core.BridgeClipboardCopyOutcome> Function(
    FutureOr<bool> Function(String),
  )
  run,
) async {
  Object? transportError;
  StackTrace? transportTrace;
  final result = await run((value) async {
    if (!isCurrent()) return false;
    try {
      return await write(value);
    } catch (error, trace) {
      transportError = error;
      transportTrace = trace;
      return false;
    }
  });
  if (result == core.BridgeClipboardCopyOutcome.unavailable &&
      transportError != null) {
    Error.throwWithStackTrace(transportError!, transportTrace!);
  }
  return result == core.BridgeClipboardCopyOutcome.copied;
}
