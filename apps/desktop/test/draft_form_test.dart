import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keeplune/application/draft_form.dart';
import 'package:keeplune/application/draft_history.dart';
import 'package:keeplune/entry_templates.dart';

void main() {
  test('field snapshots preserve originals and survive later form changes', () {
    final container = ProviderContainer.test();
    final controller = container.read(draftFormProvider.notifier);
    final fields = [
      const DraftFieldState(
        name: 'Title',
        protected: false,
        value: 'edited',
        original: 'original',
        removed: false,
        isNew: false,
      ),
    ];
    controller.update(fields: fields, tags: ['first']);
    final submitted = container.read(draftFormProvider).snapshot;
    fields.clear();
    controller.update(tags: ['later']);
    expect(submitted.fields.single.value, 'edited');
    expect(submitted.fields.single.original, 'original');
    expect(submitted.tags, ['first']);
    expect(container.read(draftFormProvider).fields.single.value, 'edited');
    expect(() => submitted.fields.clear(), throwsUnsupportedError);
    controller.clear();
    expect(container.read(draftFormProvider).fields, isEmpty);
  });

  test('form changes retain baseline and publish immutable tag snapshots', () {
    final container = ProviderContainer.test();
    final controller = container.read(draftFormProvider.notifier);
    final tags = ['original'];
    controller.update(
      group: () => 'root',
      initialGroup: () => 'root',
      tags: tags,
      initialTags: tags,
    );
    final before = container.read(draftFormProvider);
    tags.add('external mutation');
    controller.update(
      group: () => 'child',
      tags: ['new'],
      template: EntryTemplate.secureNote,
    );
    final after = container.read(draftFormProvider);
    expect(before.tags, ['original']);
    expect(after.initialTags, ['original']);
    expect(after.initialGroup, 'root');
    expect(after.group, 'child');
    expect(after.template, EntryTemplate.secureNote);
    expect(() => after.tags.add('mutation'), throwsUnsupportedError);
  });

  test('nullable group and validation errors can be explicitly cleared', () {
    final container = ProviderContainer.test();
    final controller = container.read(draftFormProvider.notifier);
    controller.update(group: () => 'root', error: () => 'invalid');
    controller.update(tags: ['tag']);
    expect(container.read(draftFormProvider).error, 'invalid');
    controller.update(group: () => null, error: () => null);
    expect(container.read(draftFormProvider).group, isNull);
    expect(container.read(draftFormProvider).error, isNull);
    expect(container.read(draftFormProvider).tags, ['tag']);
  });

  test('retiring a draft clears metadata and baseline together', () {
    final container = ProviderContainer.test();
    final controller = container.read(draftFormProvider.notifier);
    controller.update(
      group: () => 'child',
      initialGroup: () => 'root',
      tags: ['tag'],
      initialTags: ['old'],
      template: EntryTemplate.server,
      error: () => 'invalid',
    );
    controller.clear();
    final cleared = container.read(draftFormProvider);
    expect(cleared.group, isNull);
    expect(cleared.initialGroup, isNull);
    expect(cleared.tags, isEmpty);
    expect(cleared.initialTags, isEmpty);
    expect(cleared.error, isNull);
    expect(cleared.template, EntryTemplate.login);
  });

  test('form metadata does not cross window scopes', () {
    final first = ProviderContainer.test();
    final second = ProviderContainer.test();
    first
        .read(draftFormProvider.notifier)
        .update(tags: ['private'], error: () => 'invalid');
    expect(second.read(draftFormProvider).tags, isEmpty);
    expect(second.read(draftFormProvider).error, isNull);
  });
}
