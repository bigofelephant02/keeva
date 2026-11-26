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
}
