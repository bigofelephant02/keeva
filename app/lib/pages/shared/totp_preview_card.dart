import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../../theme/theme.dart';
import '../../ui/ui.dart';

/// Formats a TOTP digit string into two space-separated halves, or `'—'` when
/// empty, null, or expired (`remainingMs <= 0`).
String formatTotpCode(String? code, {int? remainingMs}) {
  if (code == null || code.isEmpty) return '—';
  if (remainingMs != null && remainingMs <= 0) return '—';
  final half = code.length ~/ 2;
  if (half == 0) return code;
  return '${code.substring(0, half)} ${code.substring(half)}';
}

/// Converts remaining milliseconds into ceiling whole seconds (`0` when `<= 0`).
int totpRemainingSeconds(int remainingMs) {
  if (remainingMs <= 0) return 0;
  const second = Duration.millisecondsPerSecond;
  return (remainingMs + second - 1) ~/ second;
}

/// Returns true during the expiry warning window: remaining `<= 5s`, or the
/// final 1/3 of a short period (at least 1s).
bool isTotpUrgent(int remainingSeconds, int period) {
  if (remainingSeconds <= 0 || period <= 0) return false;
  final third = period ~/ 3;
  final threshold = third < 1 ? 1 : (third > 5 ? 5 : third);
  return remainingSeconds <= threshold;
}

/// Second-aligned TOTP countdown controller with an injectable [now] clock.
///
/// Extends [ValueNotifier<int>] so consumers can bind it to
/// [ValueListenableBuilder] or [ListenableBuilder] without duplicating timers.
class TotpCountdownController extends ValueNotifier<int> {
  TotpCountdownController({DateTime Function()? now, this.onExpired})
    : _now = now ?? DateTime.now,
      super(0);

  final DateTime Function() _now;
  VoidCallback? onExpired;

  Timer? _timer;
  int? _validUntilMs;
  int _generation = 0;
  bool _paused = false;
  bool _disposed = false;

  bool get isActive => _validUntilMs != null && !_disposed;

  int get remainingMs {
    final target = _validUntilMs;
    if (target == null) return 0;
    return target - _now().millisecondsSinceEpoch;
  }

  int get remainingSeconds => totpRemainingSeconds(remainingMs);

  /// Starts or updates the target timestamp (epoch milliseconds).
  /// Passing `null` stops ticking without calling [onExpired].
  void update(int? validUntilMs, {bool notify = true}) {
    if (_disposed) return;
    if (validUntilMs == null) {
      stop(notify: notify);
      return;
    }
    final changed = _validUntilMs != validUntilMs;
    _validUntilMs = validUntilMs;
    if (changed && notify) {
      value++;
    }
    if (changed || _timer == null) {
      _reschedule();
    }
  }

  /// Forces an immediate tick notification and reschedules the countdown timer.
  void restart(int? validUntilMs, {bool notify = true}) {
    if (_disposed) return;
    if (validUntilMs == null) {
      stop(notify: notify);
      return;
    }
    _validUntilMs = validUntilMs;
    if (notify) {
      value++;
    }
    _reschedule();
  }

  /// Stops ticking and clears the target timestamp without invoking [onExpired].
  void stop({bool notify = false}) {
    _generation++;
    _timer?.cancel();
    _timer = null;
    final hadTarget = _validUntilMs != null;
    _validUntilMs = null;
    if (notify && hadTarget && !_disposed) {
      value++;
    }
  }

  /// Pauses when backgrounded and resumes or refreshes on [AppLifecycleState.resumed].
  void handleLifecycleState(
    AppLifecycleState state, {
    bool refreshOnResume = true,
  }) {
    if (_disposed) return;
    if (state == AppLifecycleState.resumed) {
      _paused = false;
      if (_validUntilMs == null) return;
      final gen = ++_generation;
      if (refreshOnResume && onExpired != null) {
        onExpired!();
        if (_disposed ||
            _paused ||
            _validUntilMs == null ||
            _generation != gen) {
          return;
        }
      }
      value++;
      _reschedule();
    } else {
      _paused = true;
      _generation++;
      _timer?.cancel();
      _timer = null;
    }
  }

  void _reschedule() {
    _generation++;
    _timer?.cancel();
    _timer = null;
    final target = _validUntilMs;
    if (_disposed || _paused || target == null) return;
    const second = Duration.millisecondsPerSecond;
    final remaining = target - _now().millisecondsSinceEpoch;
    final delayMs = remaining > 0 ? (remaining - 1) % second + 1 : second;
    final gen = _generation;
    _timer = Timer(Duration(milliseconds: delayMs), () => _onTick(gen));
  }

  void _onTick(int gen) {
    if (_disposed || _paused || _validUntilMs == null || gen != _generation) {
      return;
    }
    _timer = null;
    value++;
    if (remainingMs <= 0) {
      onExpired?.call();
    }
    if (!_disposed && !_paused && _validUntilMs != null && gen == _generation) {
      _reschedule();
    }
  }

  @override
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    _generation++;
    _timer?.cancel();
    _timer = null;
    _validUntilMs = null;
    super.dispose();
  }
}

/// Shared TOTP preview. Rust supplies every value. Keys are
/// `<keyPrefix>-preview`, `<keyPrefix>-code` and `<keyPrefix>-countdown`.
class TotpPreviewCard extends StatelessWidget {
  const TotpPreviewCard({
    super.key,
    required this.keyPrefix,
    required this.issuer,
    required this.account,
    required this.digits,
    required this.period,
    required this.code,
    required this.remainingMs,
  });

  final String keyPrefix;
  final String? issuer;
  final String account;
  final int digits, period, remainingMs;
  final String? code;

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    final c = ui.colors;
    final amount = totpRemainingSeconds(remainingMs);
    final safePeriod = period > 0 ? period : 1;
    final displaySeconds = amount > safePeriod ? safePeriod : amount;
    final urgent =
        displaySeconds > 0 && isTotpUrgent(displaySeconds, safePeriod);
    final display = formatTotpCode(code, remainingMs: remainingMs);
    const tabular = [FontFeature.tabularFigures()];
    Widget metadata(String label, String text) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: ui.style(ui.type.caption, color: c.onSurfaceVariant),
        ),
        Text(text, style: ui.style(ui.type.body, color: c.onSurface)),
      ],
    );
    return Container(
      key: Key('$keyPrefix-preview'),
      padding: const EdgeInsets.all(KSpace.md),
      decoration: BoxDecoration(
        color: c.container,
        borderRadius: BorderRadius.circular(KRadius.notice),
        border: Border.all(color: c.outline, width: KStroke.border),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        spacing: KSpace.sm,
        children: [
          if (issuer case final name? when name.isNotEmpty)
            metadata('发行方', name),
          if (account.isNotEmpty) metadata('用户名', account),
          metadata('配置', '$digits 位 · $period 秒'),
          Divider(
            height: KStroke.border,
            thickness: KStroke.border,
            color: c.outline,
          ),
          Row(
            spacing: KSpace.sm,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  spacing: KSpace.xs,
                  children: [
                    Text(
                      display,
                      key: Key('$keyPrefix-code'),
                      style: ui
                          .style(
                            KTypeTokens.totpCode,
                            color: urgent ? c.error : c.onSurface,
                          )
                          .copyWith(
                            fontFeatures: tabular,
                            letterSpacing: KTypeTokens.totpCodeSpacing,
                          ),
                    ),
                    Text(
                      amount > 0 ? '剩 $displaySeconds 秒' : '等待刷新',
                      key: Key('$keyPrefix-countdown'),
                      style: ui
                          .style(
                            ui.type.caption,
                            color: urgent ? c.error : c.onSurfaceVariant,
                          )
                          .copyWith(fontFeatures: tabular),
                    ),
                  ],
                ),
              ),
              KTotpRing(
                remainingSeconds: displaySeconds,
                period: safePeriod,
                urgent: urgent,
                size: KControlShared.totpRingLarge,
              ),
            ],
          ),
        ],
      ),
    );
  }
}
