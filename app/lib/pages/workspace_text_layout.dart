import 'package:material_ui/material_ui.dart';

/// Bounded LRU cache for repeated text layout measurements in workspace panes.
class WorkspaceTextLayoutCache {
  WorkspaceTextLayoutCache({this.maxEntries = 512})
    : assert(maxEntries >= 0, 'maxEntries must be non-negative');

  final int maxEntries;
  final _entries = <Object, Object>{};
  int _computations = 0;
  int _hits = 0;

  /// Number of [TextPainter] measurement passes executed on cache misses.
  int get computations => _computations;

  /// Number of measurements satisfied directly from the cache.
  int get hits => _hits;

  /// Number of cached layout entries currently stored.
  int get length => _entries.length;

  /// Clears all cached measurements and resets telemetry counters.
  void clear() {
    _entries.clear();
    _computations = 0;
    _hits = 0;
  }

  /// Checks whether [text] exceeds [maxLines] within [maxWidth], caching results.
  bool exceedsMaxLines({
    required String text,
    required int maxLines,
    required double maxWidth,
    required TextStyle style,
    required TextDirection textDirection,
    TextScaler textScaler = TextScaler.noScaling,
    Locale? locale,
  }) {
    if (text.isEmpty || maxWidth.isNaN) return false;
    if (maxLines <= 0 || _exceedsByNewlines(text, maxLines)) {
      return true;
    }

    final key = (
      _LayoutKind.overflow,
      text,
      maxLines,
      maxWidth,
      style,
      textDirection,
      textScaler,
      locale,
    );
    final cached = _lookup<bool>(key);
    if (cached != null) return cached;

    _computations++;
    final painter = TextPainter(
      text: TextSpan(text: text, style: style),
      textDirection: textDirection,
      textScaler: textScaler,
      locale: locale,
      maxLines: maxLines,
    );
    try {
      painter.layout(maxWidth: maxWidth);
      final exceeds = painter.didExceedMaxLines;
      _insert(key, exceeds);
      return exceeds;
    } finally {
      painter.dispose();
    }
  }

  /// Fits an email address inside [maxWidth] by middle-truncating its local
  /// part while retaining the `@domain` suffix when space allows.
  String fitEmailUsername({
    required String username,
    required double maxWidth,
    required TextStyle style,
    required TextDirection textDirection,
    TextScaler textScaler = TextScaler.noScaling,
    Locale? locale,
  }) {
    final at = username.lastIndexOf('@');
    if (at <= 0 || at == username.length - 1) return username;
    if (!maxWidth.isFinite || maxWidth <= 0) return username;

    final key = (
      _LayoutKind.emailFit,
      username,
      maxWidth,
      style,
      textDirection,
      textScaler,
      locale,
    );
    final cached = _lookup<String>(key);
    if (cached != null) return cached;

    _computations++;
    final fitted = _computeEmailFit(
      username: username,
      at: at,
      maxWidth: maxWidth,
      style: style,
      textDirection: textDirection,
      textScaler: textScaler,
      locale: locale,
    );
    _insert(key, fitted);
    return fitted;
  }

  T? _lookup<T extends Object>(Object key) {
    final value = _entries.remove(key);
    if (value == null) return null;
    _entries[key] = value;
    _hits++;
    return value as T;
  }

  void _insert(Object key, Object value) {
    if (maxEntries <= 0) return;
    _entries.remove(key);
    if (_entries.length >= maxEntries) {
      _entries.remove(_entries.keys.first);
    }
    _entries[key] = value;
  }
}

enum _LayoutKind { overflow, emailFit }

/// Scoped [WorkspaceTextLayoutCache] bound to an unlocked workspace lifetime.
class WorkspaceTextLayoutScope extends InheritedWidget {
  const WorkspaceTextLayoutScope({
    super.key,
    required this.cache,
    required super.child,
  });

  final WorkspaceTextLayoutCache cache;

  /// Returns the enclosing [WorkspaceTextLayoutCache], if any.
  static WorkspaceTextLayoutCache? maybeOf(BuildContext context) => context
      .dependOnInheritedWidgetOfExactType<WorkspaceTextLayoutScope>()
      ?.cache;

  @override
  bool updateShouldNotify(WorkspaceTextLayoutScope oldWidget) =>
      !identical(cache, oldWidget.cache);
}

/// Returns whether [text] exceeds [maxLines] at [maxWidth] using [cache].
bool textExceedsMaxLines({
  required String text,
  required int maxLines,
  required double maxWidth,
  required TextStyle style,
  required TextDirection textDirection,
  TextScaler textScaler = TextScaler.noScaling,
  Locale? locale,
  required WorkspaceTextLayoutCache cache,
}) => cache.exceedsMaxLines(
  text: text,
  maxLines: maxLines,
  maxWidth: maxWidth,
  style: style,
  textDirection: textDirection,
  textScaler: textScaler,
  locale: locale,
);

/// Fits [username] within [maxWidth] using middle truncation for emails.
String fitEmailUsername({
  required String username,
  required double maxWidth,
  required TextStyle style,
  required TextDirection textDirection,
  TextScaler textScaler = TextScaler.noScaling,
  Locale? locale,
  required WorkspaceTextLayoutCache cache,
}) => cache.fitEmailUsername(
  username: username,
  maxWidth: maxWidth,
  style: style,
  textDirection: textDirection,
  textScaler: textScaler,
  locale: locale,
);

bool _exceedsByNewlines(String text, int maxLines) {
  var breaks = 0;
  for (var i = 0; i < text.length; i++) {
    final unit = text.codeUnitAt(i);
    if (unit == 0x0A) {
      breaks++;
    } else if (unit != 0x0D && breaks >= maxLines) {
      return true;
    }
  }
  return false;
}

String _computeEmailFit({
  required String username,
  required int at,
  required double maxWidth,
  required TextStyle style,
  required TextDirection textDirection,
  required TextScaler textScaler,
  required Locale? locale,
}) {
  final measure = TextPainter(
    textDirection: textDirection,
    textScaler: textScaler,
    locale: locale,
    maxLines: 1,
  );

  double widthOf(String value) {
    measure.text = TextSpan(text: value, style: style);
    measure.layout();
    return measure.width.ceilToDouble();
  }

  String fitSegment(
    String value,
    double available, {
    bool keepEnd = false,
    String tail = '',
  }) {
    if (widthOf('$value$tail') <= available) return value;
    if (widthOf('…$tail') > available) return '';
    final chars = value.characters.toList();
    String cut(int count) => keepEnd
        ? '…${chars.skip(chars.length - count).join()}'
        : '${chars.take(count).join()}…';
    var low = 0;
    var high = chars.length;
    while (low < high) {
      final middle = (low + high + 1) ~/ 2;
      if (widthOf('${cut(middle)}$tail') <= available) {
        low = middle;
      } else {
        high = middle - 1;
      }
    }
    return cut(low);
  }

  try {
    if (widthOf(username) <= maxWidth) return username;
    final local = username.substring(0, at);
    final domain = username.substring(at + 1);
    final minimumPrefix = '${local.characters.first}…@';
    final retainedDomain = fitSegment(
      domain,
      maxWidth - widthOf(minimumPrefix),
      keepEnd: true,
    );
    if (retainedDomain.isEmpty) return username;
    final tail = '@$retainedDomain';
    return '${fitSegment(local, maxWidth, tail: tail)}$tail';
  } finally {
    measure.dispose();
  }
}
