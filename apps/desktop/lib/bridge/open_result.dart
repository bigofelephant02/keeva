/// Typed open result at the Flutter boundary. Still MethodChannel, not FRB.
class BridgeOpenResult {
  const BridgeOpenResult({
    required this.name,
    required this.selection,
    required this.recovery,
    this.readOnlyNotice,
  });
  final String name;
  final String selection;
  final int recovery;
  final String? readOnlyNotice;

  static BridgeOpenResult? parse(Object? raw) {
    if (raw is! Map || raw['name'] is! String || raw['selection'] is! String) {
      return null;
    }
    final recovery = raw['recovery'] ?? 0;
    if (recovery is! int) return null;
    final notice = raw['readOnlyNotice'];
    if (notice != null && notice is! String) return null;
    return BridgeOpenResult(
      name: raw['name'] as String,
      selection: raw['selection'] as String,
      recovery: recovery,
      readOnlyNotice: notice as String?,
    );
  }
}
