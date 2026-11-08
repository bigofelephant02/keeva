import 'dart:convert';

/// Persistent recent ordering for adapters that provide a local file locator.
/// Storage sees only serialized locators, never credentials or vault content.
class RecentFileHistory {
  RecentFileHistory(this.read, this.write);

  final Future<String?> Function() read;
  final Future<void> Function(String) write;
  static const limit = 10;
  Future<void> _pending = Future.value();

  Future<List<String>> _load() async {
    final value = await read();
    if (value == null) return const [];
    final paths = jsonDecode(value);
    if (paths is! List ||
        paths.length > limit ||
        paths.any((path) => path is! String || path.isEmpty)) {
      throw const FormatException('Invalid recent file history');
    }
    final result = paths.cast<String>();
    if (result.toSet().length != result.length) {
      throw const FormatException('Duplicate recent file locator');
    }
    return result;
  }

  Future<List<String>> locations() async {
    await _pending;
    return _load();
  }

  Future<void> remember(String path) =>
      _mutate((old) => [path, ...old.where((item) => item != path)]);

  Future<void> forget(String path) =>
      _mutate((old) => old.where((item) => item != path));

  Future<void> clear() => _mutate((_) => const []);

  Future<void> _mutate(Iterable<String> Function(List<String>) update) {
    final result = _pending.then((_) async {
      await write(jsonEncode(update(await _load()).take(limit).toList()));
    });
    _pending = result.then<void>((_) {}, onError: (Object _, StackTrace __) {});
    return result;
  }
}
