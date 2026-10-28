/// Typed lifecycle values at the Flutter boundary. Still MethodChannel, not FRB.
class BridgeEditingState {
  const BridgeEditingState({required this.dirty, required this.authorized});
  final bool dirty;
  final bool authorized;

  static BridgeEditingState? parse(Object? raw) {
    if (raw is! Map || raw['dirty'] is! bool || raw['authorized'] is! bool) {
      return null;
    }
    return BridgeEditingState(
      dirty: raw['dirty'] as bool,
      authorized: raw['authorized'] as bool,
    );
  }
}

class BridgeUnlockState {
  const BridgeUnlockState({
    required this.host,
    required this.handle,
    required this.epoch,
    required this.editable,
    required this.selection,
  });
  final int host;
  final int handle;
  final int epoch;
  final bool editable;
  final String selection;

  static BridgeUnlockState? parse(Object? raw) {
    if (raw is! Map ||
        raw['host'] is! int ||
        (raw['host'] as int) <= 0 ||
        raw['handle'] is! int ||
        raw['epoch'] is! int ||
        raw['editable'] is! bool ||
        raw['selection'] is! String) {
      return null;
    }
    return BridgeUnlockState(
      host: raw['host'] as int,
      handle: raw['handle'] as int,
      epoch: raw['epoch'] as int,
      editable: raw['editable'] as bool,
      selection: raw['selection'] as String,
    );
  }
}
