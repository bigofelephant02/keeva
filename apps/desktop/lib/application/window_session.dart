import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../bridge/editing_state.dart';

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
}

final windowSessionProvider =
    NotifierProvider<WindowSessionController, WindowSession>(
      WindowSessionController.new,
    );

class WindowSessionController extends Notifier<WindowSession> {
  @override
  WindowSession build() => WindowSession(operation: 0);

  int advance() {
    state = WindowSession._(
      operation: state.operation + 1,
      session: state.session,
      arguments: state.arguments,
    );
    return state.operation;
  }

  bool publish(BridgeUnlockState session, {required int operation}) {
    if (operation != state.operation) return false;
    state = WindowSession(operation: operation, session: session);
    return true;
  }

  void clearSession() {
    state = WindowSession(operation: state.operation);
  }
}
