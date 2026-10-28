import '../src/rust/api.dart' as frb;

/// Minimal list projection used by both FRB and the legacy channel.
class BridgeEntryPage {
  const BridgeEntryPage({
    required this.epoch,
    required this.total,
    required this.entries,
  });
  final int epoch;
  final int total;
  final List<Map<String, dynamic>> entries;

  static BridgeEntryPage? fromFrb(frb.BridgeEntryPage page) {
    final maxInt = BigInt.from(0x7fffffffffffffff);
    if (page.epoch < BigInt.zero ||
        page.epoch > maxInt ||
        page.offset < BigInt.zero ||
        page.offset > maxInt ||
        page.total < BigInt.zero ||
        page.total > maxInt ||
        page.entries.any((entry) => entry.id.isEmpty)) {
      return null;
    }
    return BridgeEntryPage(
      epoch: page.epoch.toInt(),
      total: page.total.toInt(),
      entries: [
        for (final entry in page.entries)
          {'id': entry.id, 'title': entry.title, 'username': entry.username},
      ],
    );
  }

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
