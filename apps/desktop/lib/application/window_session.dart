import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/legacy.dart';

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

final windowSessionProvider = ChangeNotifierProvider<WindowSessionController>(
  (_) => WindowSessionController(),
);

/// Owns the current reference and generation for one vault window.
class WindowSessionController extends ValueNotifier<WindowSession> {
  WindowSessionController() : super(WindowSession(operation: 0));

  int advance() {
    value = value.advance();
    return value.operation;
  }

  bool publish(BridgeUnlockState session, {required int operation}) {
    final next = value.publish(session, operation: operation);
    if (next == null) return false;
    value = next;
    return true;
  }

  void clearSession({bool revokePending = false}) {
    value = revokePending ? value.retire() : value.withSession(null);
  }
}
