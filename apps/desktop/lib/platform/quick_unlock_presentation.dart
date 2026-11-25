/// Non-sensitive display projection supplied by the main Flutter host after a
/// typed Rust query. It is never persisted as an application preference.
class QuickUnlockPresentation {
  const QuickUnlockPresentation({
    this.configured = false,
    this.canEnable = false,
    this.canDisable = false,
    this.working = false,
    this.error,
  });
  final bool configured, canEnable, canDisable, working;
  final String? error;

  bool allowsChange(bool enabled, {required bool available}) =>
      !working && (enabled ? available && canEnable : canDisable);

  QuickUnlockPresentation pendingChange() => QuickUnlockPresentation(
    configured: configured,
    canEnable: false,
    canDisable: false,
    working: true,
  );

  static QuickUnlockPresentation? parse(Object? raw) {
    if (raw is! Map ||
        raw['configured'] is! bool ||
        raw['canEnable'] is! bool ||
        raw['canDisable'] is! bool ||
        raw['working'] is! bool ||
        (raw['error'] != null && raw['error'] is! String))
      return null;
    return QuickUnlockPresentation(
      configured: raw['configured'] as bool,
      canEnable: raw['canEnable'] as bool,
      canDisable: raw['canDisable'] as bool,
      working: raw['working'] as bool,
      error: raw['error'] as String?,
    );
  }

  // The window uses the presentation string to coalesce equivalent updates.
  @override
  String toString() => toMap().toString();

  Map<String, dynamic> toMap() => {
    'configured': configured,
    'canEnable': canEnable,
    'canDisable': canDisable,
    'working': working,
    'error': error,
  };
}
