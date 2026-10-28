import '../src/rust/api.dart' as frb;

/// Validates the legacy MethodChannel snapshot while migration remains active.
class BridgeHostSession {
  const BridgeHostSession({
    required this.handle,
    required this.epoch,
    required this.unlocked,
  });
  final int handle;
  final int epoch;
  final bool unlocked;
}

class BridgeHostState {
  const BridgeHostState({required this.generation, required this.sessions});
  final int generation;
  final List<BridgeHostSession> sessions;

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

  static BridgeHostState? parse(Object? raw) {
    if (raw is! Map) return null;
    final generation = raw['generation'] ?? 0;
    final sessions = raw['sessions'];
    if (generation is! int || generation < 0 || sessions is! List) return null;
    final parsed = <BridgeHostSession>[];
    for (final value in sessions) {
      if (value is! Map ||
          value['handle'] is! int ||
          value['epoch'] is! int ||
          value['unlocked'] is! bool) {
        return null;
      }
      parsed.add(
        BridgeHostSession(
          handle: value['handle'] as int,
          epoch: value['epoch'] as int,
          unlocked: value['unlocked'] as bool,
        ),
      );
    }
    return BridgeHostState(generation: generation, sessions: parsed);
  }

  bool contains({required int handle, required int epoch}) => sessions.any(
    (session) =>
        session.handle == handle && session.epoch == epoch && session.unlocked,
  );
}
