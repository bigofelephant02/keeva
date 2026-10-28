/// Typed entry page at the Flutter boundary. Still MethodChannel, not FRB.
class BridgeEntryPage {
  const BridgeEntryPage({
    required this.epoch,
    required this.total,
    required this.entries,
  });
  final int epoch;
  final int total;
  final List<Map<String, dynamic>> entries;

  static BridgeEntryPage? parse(Object? raw) {
    if (raw is! Map ||
        raw['epoch'] is! int ||
        raw['total'] is! int ||
        raw['entries'] is! List) {
      return null;
    }
    final entries = <Map<String, dynamic>>[];
    for (final value in raw['entries'] as List) {
      if (value is! Map || value['id'] is! String) return null;
      entries.add(Map<String, dynamic>.from(value));
    }
    return BridgeEntryPage(
      epoch: raw['epoch'] as int,
      total: raw['total'] as int,
      entries: entries,
    );
  }
}
