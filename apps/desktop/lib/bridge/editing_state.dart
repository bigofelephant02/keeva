/// Window reference to an explicitly unlocked Rust session.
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
