import 'dart:async';

import 'package:material_ui/material_ui.dart';

/// Temporary reveal grant returned by Core (`value` + epoch `deadlineMs`).
typedef RevealGrant = ({String value, int deadlineMs});

typedef _ActiveReveal = ({
  String value,
  int deadlineMs,
  int generation,
  Timer timer,
});

/// Tracks temporary field reveal grants with lifecycle hiding and clock expiry.
class ReaderRevealTracker {
  ReaderRevealTracker({DateTime Function()? clock, required this.onChanged})
    : _clock = clock ?? DateTime.now;

  DateTime Function() _clock;
  final VoidCallback onChanged;
  final _reveals = <String, _ActiveReveal>{};
  int _nextGeneration = 0;
  bool _disposed = false;

  /// Updates the clock used for expiry checks without recreating the tracker.
  set clock(DateTime Function()? value) => _clock = value ?? DateTime.now;

  bool get isEmpty => _reveals.isEmpty;
  bool get isNotEmpty => _reveals.isNotEmpty;

  int _nowMs() => _clock().millisecondsSinceEpoch;

  /// Returns the currently valid secret for [key], silently purging it if expired.
  String? revealedValue(String key) {
    final entry = _reveals[key];
    if (entry == null) return null;
    if (_nowMs() >= entry.deadlineMs) {
      hide(key);
      return null;
    }
    return entry.value;
  }

  /// Purges all expired grants according to the current clock; returns whether
  /// any grant was removed.
  bool purgeExpired() {
    if (_reveals.isEmpty) return false;
    final now = _nowMs();
    final expired = [
      for (final entry in _reveals.entries)
        if (entry.value.deadlineMs <= now) entry.key,
    ];
    for (final key in expired) {
      hide(key);
    }
    return expired.isNotEmpty;
  }

  /// Cancels and removes the reveal grant for [key], if present.
  bool hide(String key) {
    final removed = _reveals.remove(key);
    if (removed == null) return false;
    removed.timer.cancel();
    return true;
  }

  /// Cancels all active timers and removes all revealed grants.
  bool clear() {
    if (_reveals.isEmpty) return false;
    for (final entry in _reveals.values) {
      entry.timer.cancel();
    }
    _reveals.clear();
    return true;
  }

  /// Toggles the reveal state of [key], purging expired grants and respecting
  /// [hideRevealed] before calling [loadGrant].
  void toggle(
    String key,
    RevealGrant Function() loadGrant, {
    bool hideRevealed = false,
  }) {
    if (_disposed) return;
    final purged = purgeExpired();
    if (hide(key)) {
      onChanged();
      return;
    }
    if (hideRevealed) {
      if (purged) onChanged();
      return;
    }
    final grant = loadGrant();
    final remaining = grant.deadlineMs - _nowMs();
    if (remaining <= 0) {
      if (purged) onChanged();
      return;
    }
    final generation = ++_nextGeneration;
    final timer = Timer(
      Duration(milliseconds: remaining),
      () => _onTimerExpired(key, generation),
    );
    _reveals[key] = (
      value: grant.value,
      deadlineMs: grant.deadlineMs,
      generation: generation,
      timer: timer,
    );
    onChanged();
  }

  /// Clears all revealed secrets immediately when backgrounded/hidden and purges
  /// expired grants when resumed.
  void handleLifecycleState(AppLifecycleState state) {
    if (_disposed) return;
    if (state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden) {
      if (clear()) onChanged();
    } else if (state == AppLifecycleState.resumed) {
      if (purgeExpired()) onChanged();
    }
  }

  void _onTimerExpired(String key, int generation) {
    if (_disposed) return;
    final current = _reveals[key];
    if (current == null || current.generation != generation) return;
    _reveals.remove(key);
    onChanged();
  }

  /// Disposes the tracker and cancels all active reveal timers.
  void dispose() {
    _disposed = true;
    clear();
  }
}
