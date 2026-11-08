import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../bridge/editing_state.dart';
import '../bridge/session_write_state.dart';

/// Observe the Rust session before showing its workspace. A lock or source
/// replacement cancels publication even when Rust has already accepted unlock.
Future<bool> confirmWindowSession(
  BridgeUnlockState session, {
  required bool Function() isCurrent,
}) async {
  if (!isCurrent()) return false;
  try {
    await readSessionWriteState(session, isCurrent: isCurrent);
  } on PlatformException {
    if (!isCurrent()) return false;
    rethrow;
  }
  return isCurrent();
}

/// A UI reference to the Rust-owned session, never a decrypted vault model.
class WindowSession {
  WindowSession({required this.operation, this.session})
    : arguments = session == null
          ? null
          : Map<String, dynamic>.unmodifiable({
              'host': session.host,
              'handle': session.handle,
              'epoch': session.epoch,
              'editable': session.editable,
              'selection': session.selection,
            });
  WindowSession._({
    required this.operation,
    required this.session,
    required this.arguments,
  });
  final int operation;
  final BridgeUnlockState? session;
  // Stable identity while the session is unchanged: callers may capture this
  // reference to reject results after a session replacement.
  final Map<String, dynamic>? arguments;

  WindowSession advance() => WindowSession._(
    operation: operation + 1,
    session: session,
    arguments: arguments,
  );

  WindowSession withSession(BridgeUnlockState? next) =>
      WindowSession(operation: operation, session: next);

  WindowSession retire() => WindowSession(operation: operation + 1);

  bool accepts(int generation) => operation == generation;

  WindowSession? publish(BridgeUnlockState next, {required int operation}) =>
      accepts(operation) ? withSession(next) : null;
}

final windowSessionProvider =
    NotifierProvider<WindowSessionController, WindowSession>(
      WindowSessionController.new,
    );

class WindowSessionController extends Notifier<WindowSession> {
  @override
  WindowSession build() => WindowSession(operation: 0);

  int advance() {
    state = state.advance();
    return state.operation;
  }

  bool publish(BridgeUnlockState session, {required int operation}) {
    final next = state.publish(session, operation: operation);
    if (next == null) return false;
    state = next;
    return true;
  }

  void clearSession({bool revokePending = false}) {
    state = revokePending ? state.retire() : state.withSession(null);
  }
}
