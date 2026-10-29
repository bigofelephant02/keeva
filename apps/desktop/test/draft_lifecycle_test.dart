import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keeplune/application/draft_lifecycle.dart';

void main() {
  test(
    'closed and loading drafts cannot save or accept obsolete load results',
    () {
      final container = ProviderContainer.test();
      final controller = container.read(draftLifecycleProvider.notifier);
      expect(controller.beginSave(0), isFalse);
      final first = controller.begin(creating: false);
      expect(controller.beginSave(first), isFalse);
      controller.close();
      final reopened = controller.begin(creating: false);
      expect(controller.loaded(first), isFalse);
      expect(container.read(draftLifecycleProvider).loading, isTrue);
      expect(controller.loaded(reopened), isTrue);
      expect(controller.accepts(first), isFalse);
    },
  );

  test(
    'disk retry keeps accepted candidate staged and rejects duplicate submit',
    () {
      final container = ProviderContainer.test();
      final controller = container.read(draftLifecycleProvider.notifier);
      final instance = controller.begin(creating: true);
      expect(controller.beginSave(instance), isTrue);
      expect(controller.beginSave(instance), isFalse);
      expect(controller.markStaged(instance), isTrue);
      expect(controller.saveFailed(instance), isTrue);
      expect(container.read(draftLifecycleProvider).staged, isTrue);
      expect(container.read(draftLifecycleProvider).creating, isTrue);
      expect(controller.beginSave(instance), isTrue);
      expect(
        container.read(draftLifecycleProvider).phase,
        DraftPhase.stagedSaving,
      );
      controller.close();
      expect(controller.saveFailed(instance), isFalse);
      expect(controller.markStaged(instance), isFalse);
      expect(container.read(draftLifecycleProvider).open, isFalse);
      expect(container.read(draftLifecycleProvider).creating, isFalse);
    },
  );

  test(
    'candidate failure returns an editable draft without marking it staged',
    () {
      final container = ProviderContainer.test();
      final controller = container.read(draftLifecycleProvider.notifier);
      final instance = controller.begin(creating: false);
      controller.loaded(instance);
      controller.beginSave(instance);
      controller.saveFailed(instance);
      expect(container.read(draftLifecycleProvider).phase, DraftPhase.editing);
      expect(container.read(draftLifecycleProvider).staged, isFalse);
    },
  );
}
