import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:keeplune/main.dart' as app;

// Platform worker completion is not equivalent to Flutter frame settlement.
// Wait for an observable state, with a wall-clock bound; never dump fields.
Future<void> waitFor(WidgetTester tester, Finder finder) async {
  final deadline = DateTime.now().add(const Duration(seconds: 90));
  while (finder.evaluate().isEmpty && DateTime.now().isBefore(deadline)) {
    await tester.pump(const Duration(milliseconds: 50));
  }
  expect(
    finder.evaluate().isNotEmpty,
    isTrue,
    reason: 'expected lifecycle state before timeout',
  );
}

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets(
    'sandbox application opens synthetic fixture, authenticates and locks',
    (tester) async {
      // integration_test leaves the real OS keyboard connected by default.
      // Register the documented test keyboard before using tester.enterText.
      tester.testTextInput.register();
      addTearDown(tester.testTextInput.unregister);
      app.main();
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('open')));
      await waitFor(tester, find.byKey(const Key('password')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('password')), findsOneWidget);
      await tester.enterText(
        find.byKey(const Key('password')),
        'synthetic-wrong',
      );
      await tester.tap(find.byKey(const Key('unlock')));
      await tester.pumpAndSettle();
      await waitFor(tester, find.byKey(const Key('error')));
      expect(find.byKey(const Key('error')), findsOneWidget);
      expect(find.byKey(const Key('entry-0')), findsNothing);
      await tester.enterText(find.byKey(const Key('password')), 'fixture-only');
      expect(
        tester
                .widget<TextField>(find.byKey(const Key('password')))
                .controller!
                .text ==
            'fixture-only',
        isTrue,
      );
      await tester.tap(find.byKey(const Key('unlock')));
      await waitFor(tester, find.byKey(const Key('entry-0')));
      expect(find.byKey(const Key('entry-0')), findsOneWidget);
      expect(find.byKey(const Key('entry-1')), findsOneWidget);
      expect(find.byKey(const Key('write-restrictions')), findsNothing);

      await tester.enterText(
        find.byKey(const Key('filter')),
        'no-matching-synthetic-entry',
      );
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('entry-0')), findsNothing);
      await tester.tap(find.byKey(const Key('lock')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('entry-0')), findsNothing);
      expect(find.byKey(const Key('open')), findsOneWidget);
      expect(find.byKey(const Key('write-restrictions')), findsNothing);
      // Run a second open to exercise source re-registration after Rust lock_all.
      await tester.tap(find.byKey(const Key('open')));
      await waitFor(tester, find.byKey(const Key('password')));
      await tester.enterText(find.byKey(const Key('password')), 'fixture-only');
      await tester.tap(find.byKey(const Key('unlock')));
      await waitFor(tester, find.byKey(const Key('entry-1')));
      expect(find.byKey(const Key('entry-1')), findsOneWidget);
      await tester.tap(find.byKey(const Key('lock')));
      await tester.pumpAndSettle();
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
