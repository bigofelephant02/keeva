/// Tracks the single active settings write or location operation.
class SettingsPendingWork {
  Future<void>? _pending;

  Future<void> run(Future<void> Function() action) {
    if (_pending case final pending?) return pending;
    late final Future<void> work;
    work = action().whenComplete(() {
      if (identical(_pending, work)) _pending = null;
    });
    _pending = work;
    return work;
  }

  Future<void> flush() async {
    await _pending;
  }

  void reset() => _pending = null;
}
