import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keeplune/application/draft_history.dart';
import 'package:keeplune/entry_templates.dart';

WorkspaceDraft draft(String value) => WorkspaceDraft(
  fields: [
    DraftFieldState(
      name: 'Title',
      protected: false,
      value: value,
      original: 'committed',
      removed: false,
      isNew: false,
    ),
  ],
  group: 'synthetic-root',
  template: EntryTemplate.login,
  tags: [],
);

void main() {
  test('history restores committed baseline and bounds retained snapshots', () {
    final container = ProviderContainer.test();
    final history = container.read(draftHistoryProvider.notifier);
    history.reset(draft('committed'));
    for (var i = 1; i <= 64; i++) {
      history.record(draft('revision-$i'), immediate: true);
    }
    expect(container.read(draftHistoryProvider).undo.length, 60);
    final restored = history.undo(draft('revision-64'))!;
    expect(restored.fields.single.original, 'committed');
    expect(history.redo()!.fields.single.value, 'revision-64');
    expect(() => restored.fields.clear(), throwsUnsupportedError);
  });

  testWidgets(
    'new typing branches redo immediately and clear cancels delayed history',
    (tester) async {
      late DraftHistoryController history;
      late ProviderContainer container;
      await tester.pumpWidget(
        ProviderScope(
          overrides: [
            draftHistoryProvider.overrideWith(DraftHistoryController.new),
          ],
          child: Consumer(
            builder: (context, ref, _) {
              history = ref.read(draftHistoryProvider.notifier);
              container = ProviderScope.containerOf(context);
              return const SizedBox.shrink();
            },
          ),
        ),
      );
      history.reset(draft('committed'));
      history.record(draft('first'), immediate: true);
      history.undo(draft('first'));
      expect(container.read(draftHistoryProvider).canRedo, isTrue);
      history.record(draft('new branch'));
      expect(container.read(draftHistoryProvider).canRedo, isFalse);
      await tester.pump(const Duration(milliseconds: 400));
      expect(
        container.read(draftHistoryProvider).undo.last.fields.single.value,
        'new branch',
      );
      history.record(draft('pending synthetic'));
      history.clear();
      await tester.pump(const Duration(milliseconds: 400));
      expect(container.read(draftHistoryProvider).undo, isEmpty);
      expect(container.read(draftHistoryProvider).redo, isEmpty);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );

  testWidgets('unmounting the window scope cancels a pending draft timer', (
    tester,
  ) async {
    late DraftHistoryController history;
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          draftHistoryProvider.overrideWith(DraftHistoryController.new),
        ],
        child: Consumer(
          builder: (_, ref, _) {
            history = ref.read(draftHistoryProvider.notifier);
            return const SizedBox.shrink();
          },
        ),
      ),
    );
    history.reset(draft('committed'));
    history.record(draft('pending synthetic'));
    await tester.pumpWidget(const SizedBox.shrink());
    // Do not advance fake time: test binding also checks no timer was retained.
    expect(tester.takeException(), isNull);
  });
}
