import 'dart:convert';

/// Persistent startup locator for adapters that provide a local file locator.
/// Storage sees only serialized locators, never credentials or vault content.
class LastOpenedFile {
  LastOpenedFile(this.read, this.write);

  final Future<String?> Function() read;
  final Future<void> Function(String) write;
  static const _legacyLimit = 10;
  Future<void> _pending = Future.value();

  Future<String?> lastOpened() async {
    await _pending;
    final value = await read();
    if (value == null) return null;
    final decoded = jsonDecode(value);
    if (decoded is String && decoded.isNotEmpty) return decoded;

    // Older releases stored up to ten locations in this same record.
    final paths = decoded;
    if (paths is! List ||
        paths.length > _legacyLimit ||
        paths.any((path) => path is! String || path.isEmpty)) {
      throw const FormatException('Invalid startup file locator');
    }
    final result = paths.cast<String>();
    if (result.toSet().length != result.length) {
      throw const FormatException('Duplicate recent file locator');
    }
    return result.firstOrNull;
  }

  Future<void> remember(String path) {
    final result = _pending.then((_) => write(jsonEncode(path)));
    _pending = result.then<void>((_) {}, onError: (Object _, StackTrace __) {});
    return result;
  }
}
