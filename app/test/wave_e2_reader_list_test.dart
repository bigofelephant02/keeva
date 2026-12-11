import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

import 'package:keelune/pages/shared/totp_preview_card.dart';
import 'package:keelune/pages/workspace_reader_reveals.dart';
import 'package:keelune/pages/workspace_text_layout.dart';

const _style = TextStyle(fontSize: 10);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  group('WorkspaceTextLayoutCache', () {
    test(
      'fast-paths empty text and explicit newlines without TextPainter',
      _testFastPaths,
    );
    test(
      'caches multiline overflow check with zero repeated computations',
      _testOverflowCache,
    );
    test(
      'evicts least recently used overflow entries when bounded',
      _testLruEviction,
    );
    test(
      'middle-truncates email keeping domain and caches repeated lookups',
      _testEmailMiddleTruncate,
    );
  });

  group('ReaderRevealTracker', () {
    testWidgets(
      'hides revealed secrets immediately on paused and hidden and cancels timers',
      _testRevealLifecycleHide,
    );
    testWidgets(
      'expires revealed grants via timer and injected clock',
      _testRevealExpiry,
    );
    test(
      'guards toggle when hideRevealed is true and purges expired during render',
      _testRevealGuardAndRenderPurge,
    );
  });

  group('Shared TOTP formatting and TotpCountdownController', () {
    test(
      'formatTotpCode and totpRemainingSeconds handle boundaries',
      _testTotpFormatters,
    );
    testWidgets(
      'TotpCountdownController respects injected clock and lifecycle pause/resume',
      _testTotpControllerLifecycle,
    );
  });
}

void _testFastPaths() {
  final cache = WorkspaceTextLayoutCache();

  expect(
    cache.exceedsMaxLines(
      text: '',
      maxLines: 2,
      maxWidth: 100,
      style: _style,
      textDirection: TextDirection.ltr,
    ),
    isFalse,
  );
  expect(cache.computations, 0);

  expect(
    cache.exceedsMaxLines(
      text: 'line1\nline2\nline3',
      maxLines: 2,
      maxWidth: 1000,
      style: _style,
      textDirection: TextDirection.ltr,
    ),
    isTrue,
  );
  expect(cache.computations, 0);

  final painter = TextPainter(
    text: const TextSpan(text: 'a\nb\n', style: _style),
    textDirection: TextDirection.ltr,
    maxLines: 2,
  )..layout(maxWidth: 1000);
  final expectedTrailing = painter.didExceedMaxLines;
  painter.dispose();

  expect(
    cache.exceedsMaxLines(
      text: 'a\nb\n',
      maxLines: 2,
      maxWidth: 1000,
      style: _style,
      textDirection: TextDirection.ltr,
    ),
    expectedTrailing,
  );
}

void _testOverflowCache() {
  final cache = WorkspaceTextLayoutCache();
  const longNotes = '1234567890123456789012345'; // 250px in Ahem @ 10px

  final first = cache.exceedsMaxLines(
    text: longNotes,
    maxLines: 2,
    maxWidth: 100,
    style: _style,
    textDirection: TextDirection.ltr,
  );
  expect(first, isTrue);
  expect(cache.computations, 1);
  expect(cache.hits, 0);

  final second = cache.exceedsMaxLines(
    text: longNotes,
    maxLines: 2,
    maxWidth: 100,
    style: _style,
    textDirection: TextDirection.ltr,
  );
  expect(second, isTrue);
  expect(cache.computations, 1);
  expect(cache.hits, 1);

  final fitsInThreeLines = cache.exceedsMaxLines(
    text: longNotes,
    maxLines: 3,
    maxWidth: 100,
    style: _style,
    textDirection: TextDirection.ltr,
  );
  expect(fitsInThreeLines, isFalse);
  expect(cache.computations, 2);
}

void _testLruEviction() {
  final cache = WorkspaceTextLayoutCache(maxEntries: 2);

  cache.exceedsMaxLines(
    text: 'alpha',
    maxLines: 2,
    maxWidth: 100,
    style: _style,
    textDirection: TextDirection.ltr,
  );
  cache.exceedsMaxLines(
    text: 'bravo',
    maxLines: 2,
    maxWidth: 100,
    style: _style,
    textDirection: TextDirection.ltr,
  );
  cache.exceedsMaxLines(
    text: 'alpha',
    maxLines: 2,
    maxWidth: 100,
    style: _style,
    textDirection: TextDirection.ltr,
  );
  expect(cache.computations, 2);

  cache.exceedsMaxLines(
    text: 'charlie',
    maxLines: 2,
    maxWidth: 100,
    style: _style,
    textDirection: TextDirection.ltr,
  );
  expect(cache.computations, 3);

  cache.exceedsMaxLines(
    text: 'alpha',
    maxLines: 2,
    maxWidth: 100,
    style: _style,
    textDirection: TextDirection.ltr,
  );
  expect(cache.computations, 3);

  cache.exceedsMaxLines(
    text: 'bravo',
    maxLines: 2,
    maxWidth: 100,
    style: _style,
    textDirection: TextDirection.ltr,
  );
  expect(cache.computations, 4);
}

void _testEmailMiddleTruncate() {
  final cache = WorkspaceTextLayoutCache();

  expect(
    cache.fitEmailUsername(
      username: 'plain-username-without-domain',
      maxWidth: 80,
      style: _style,
      textDirection: TextDirection.ltr,
    ),
    'plain-username-without-domain',
  );
  expect(cache.computations, 0);

  const email = 'atlas.operations.service@atlas.example';
  final fitted = cache.fitEmailUsername(
    username: email,
    maxWidth: 200,
    style: _style,
    textDirection: TextDirection.ltr,
  );
  expect(fitted, endsWith('@atlas.example'));
  expect(fitted, contains('…@atlas.example'));
  expect(fitted.length, lessThan(email.length));
  expect(cache.computations, 1);

  final cached = cache.fitEmailUsername(
    username: email,
    maxWidth: 200,
    style: _style,
    textDirection: TextDirection.ltr,
  );
  expect(cached, fitted);
  expect(cache.computations, 1);
  expect(cache.hits, 1);
}

Future<void> _testRevealLifecycleHide(WidgetTester t) async {
  for (final bgState in [AppLifecycleState.paused, AppLifecycleState.hidden]) {
    var now = DateTime.fromMillisecondsSinceEpoch(1000000);
    var changes = 0;
    final tracker = ReaderRevealTracker(
      clock: () => now,
      onChanged: () => changes++,
    );

    tracker.toggle(
      'Password',
      () => (value: 'secret-1', deadlineMs: now.millisecondsSinceEpoch + 5000),
    );
    expect(tracker.revealedValue('Password'), 'secret-1');
    expect(tracker.isNotEmpty, isTrue);
    expect(changes, 1);

    tracker.handleLifecycleState(bgState);
    expect(tracker.revealedValue('Password'), isNull);
    expect(tracker.isEmpty, isTrue);
    expect(changes, 2);

    now = now.add(const Duration(seconds: 6));
    await t.pump(const Duration(seconds: 6));
    expect(changes, 2);

    tracker.dispose();
  }
}

Future<void> _testRevealExpiry(WidgetTester t) async {
  var now = DateTime.fromMillisecondsSinceEpoch(2000000);
  var changes = 0;
  final tracker = ReaderRevealTracker(
    clock: () => now,
    onChanged: () => changes++,
  );

  tracker.toggle(
    'Password',
    () => (value: 'secret-2', deadlineMs: now.millisecondsSinceEpoch + 2000),
  );
  expect(tracker.revealedValue('Password'), 'secret-2');
  expect(changes, 1);

  now = now.add(const Duration(milliseconds: 2500));
  tracker.handleLifecycleState(AppLifecycleState.resumed);
  expect(tracker.revealedValue('Password'), isNull);
  expect(tracker.isEmpty, isTrue);
  expect(changes, 2);

  tracker.toggle(
    'Password',
    () => (value: 'secret-3', deadlineMs: now.millisecondsSinceEpoch + 1500),
  );
  expect(tracker.revealedValue('Password'), 'secret-3');
  expect(changes, 3);

  now = now.add(const Duration(milliseconds: 1500));
  await t.pump(const Duration(milliseconds: 1500));
  expect(tracker.revealedValue('Password'), isNull);
  expect(changes, 4);

  tracker.dispose();
}

void _testRevealGuardAndRenderPurge() {
  var now = DateTime.fromMillisecondsSinceEpoch(3000000);
  var changes = 0;
  var revealCalls = 0;
  final tracker = ReaderRevealTracker(
    clock: () => now,
    onChanged: () => changes++,
  );

  tracker.toggle('Password', () {
    revealCalls++;
    return (value: 'secret-4', deadlineMs: now.millisecondsSinceEpoch + 1000);
  }, hideRevealed: true);
  expect(revealCalls, 0);
  expect(tracker.revealedValue('Password'), isNull);
  expect(changes, 0);

  tracker.toggle('Password', () {
    revealCalls++;
    return (value: 'secret-4', deadlineMs: now.millisecondsSinceEpoch + 1000);
  });
  expect(revealCalls, 1);
  expect(tracker.revealedValue('Password'), 'secret-4');

  now = now.add(const Duration(milliseconds: 1000));
  expect(tracker.revealedValue('Password'), isNull);
  expect(tracker.isEmpty, isTrue);

  tracker.dispose();
}

void _testTotpFormatters() {
  expect(formatTotpCode(null), '—');
  expect(formatTotpCode(''), '—');
  expect(formatTotpCode('123456', remainingMs: 0), '—');
  expect(formatTotpCode('123456', remainingMs: -5), '—');
  expect(formatTotpCode('123456', remainingMs: 1), '123 456');
  expect(formatTotpCode('12345678', remainingMs: 1500), '1234 5678');

  expect(totpRemainingSeconds(-1), 0);
  expect(totpRemainingSeconds(0), 0);
  expect(totpRemainingSeconds(1), 1);
  expect(totpRemainingSeconds(1000), 1);
  expect(totpRemainingSeconds(1001), 2);
}

Future<void> _testTotpControllerLifecycle(WidgetTester t) async {
  var now = DateTime.fromMillisecondsSinceEpoch(1000000);
  var expiredCount = 0;
  var listenerTicks = 0;
  final controller = TotpCountdownController(
    now: () => now,
    onExpired: () => expiredCount++,
  )..addListener(() => listenerTicks++);

  controller.update(now.millisecondsSinceEpoch + 2500, notify: false);
  expect(listenerTicks, 0);
  expect(controller.remainingSeconds, 3);

  now = now.add(const Duration(milliseconds: 500));
  await t.pump(const Duration(milliseconds: 500));
  expect(listenerTicks, 1);
  expect(controller.remainingSeconds, 2);
  expect(expiredCount, 0);

  controller.handleLifecycleState(AppLifecycleState.paused);
  now = now.add(const Duration(seconds: 5));
  await t.pump(const Duration(seconds: 5));
  expect(listenerTicks, 1);
  expect(expiredCount, 0);

  controller.handleLifecycleState(AppLifecycleState.resumed);
  expect(expiredCount, 1);
  expect(listenerTicks, 2);
  expect(controller.remainingSeconds, 0);

  controller.dispose();
}
