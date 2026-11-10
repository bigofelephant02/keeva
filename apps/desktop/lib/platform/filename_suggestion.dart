/// Bounds a system save-panel suggestion without splitting UTF-8 characters.
String boundedFilenameSuggestion(
  String name, {
  required int maxBytes,
  required int replacement,
}) {
  final output = StringBuffer();
  var bytes = 0;
  for (final rune in name.runes) {
    final safe = rune == 0x2f || rune == 0x5c || rune < 0x20 || rune == 0x7f
        ? replacement
        : rune;
    final width = switch (safe) {
      < 0x80 => 1,
      < 0x800 => 2,
      < 0x10000 => 3,
      _ => 4,
    };
    if (bytes + width > maxBytes) break;
    output.writeCharCode(safe);
    bytes += width;
  }
  return output.toString();
}
