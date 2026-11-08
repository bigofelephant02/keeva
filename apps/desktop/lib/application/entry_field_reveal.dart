import 'dart:async';

import '../vault_detail_field.dart';

/// Owns only transient presentation values for the current inspector.
class EntryFieldReveal {
  final _values = <String, String>{};
  final _pending = <String>{};
  final _timers = <String, Timer>{};
  int _generation = 0;

  String? value(String field) => _values[field];
  bool isReading(String field) => _pending.contains(field);
  bool get hasRevealedFields => _values.isNotEmpty;

  Future<void> toggle(
    String field, {
    required bool Function() isCurrent,
    required Future<String> Function(bool Function()) read,
    required void Function(void Function()) update,
    required void Function(Object) onFailure,
  }) async {
    if (!isCurrent() || isReading(field)) return;
    if (_values.containsKey(field)) {
      update(() => _hide(field));
      return;
    }

    final generation = _generation;
    bool current() => generation == _generation && isCurrent();
    update(() => _pending.add(field));
    try {
      final result = await read(current);
      if (!current()) return;
      update(() {
        _values[field] = result;
        _timers[field] = Timer(entryFieldRevealDuration, () {
          if (generation == _generation) update(() => _hide(field));
        });
      });
    } catch (failure) {
      if (current()) update(() => onFailure(failure));
    } finally {
      if (generation == _generation) update(() => _pending.remove(field));
    }
  }

  void _hide(String field) {
    _values.remove(field);
    _timers.remove(field)?.cancel();
  }

  void reset() {
    _generation++;
    _values.clear();
    _pending.clear();
    for (final timer in _timers.values) {
      timer.cancel();
    }
    _timers.clear();
  }
}
