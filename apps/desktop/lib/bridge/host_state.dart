import '../src/rust/api.dart' as frb;

/// Matches one exact unlocked session in a typed, explicitly selected host.
abstract final class BridgeHostState {
  static bool containsTyped(
    frb.BridgeHostState state, {
    required int handle,
    required int epoch,
  }) => state.sessions.any(
    (session) =>
        session.handle == BigInt.from(handle) &&
        session.epoch == BigInt.from(epoch) &&
        session.unlocked,
  );
}
