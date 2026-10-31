import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keeplune/application/draft_attachments.dart';
import 'package:keeplune/application/draft_lifecycle.dart';

const item = DraftAttachment(
  name: 'synthetic.bin',
  bytes: 0,
  token: 'synthetic-token',
);

void main() {
  test('metadata projection is immutable and drops content bytes', () {
    final parsed = DraftAttachment.parse({
      'name': 'empty.bin',
      'bytes': 0,
      'token': 'opaque',
      'data': [1, 2, 3],
    }, staged: true)!;
    expect(parsed.toMap().keys, unorderedEquals(['name', 'bytes', 'token']));
    expect(() => parsed.toMap()['name'] = 'changed', throwsUnsupportedError);
    expect(DraftAttachment.parse({'name': 'bad', 'bytes': -1}), isNull);
  });

  test('save failure retains metadata and saved candidates release token ownership', () {
    final discarded = <String>[];
    final container = ProviderContainer.test(
      overrides: [
        draftAttachmentsProvider.overrideWith(
          () => DraftAttachmentsController(discard: discarded.addAll),
        ),
      ],
    );
    final lifecycle = container.read(draftLifecycleProvider.notifier);
    final attachments = container.read(draftAttachmentsProvider.notifier);
    final instance = lifecycle.begin(creating: true);
    attachments.begin(instance);
    expect(attachments.add(instance, item), isTrue);
    expect(attachments.add(instance, item), isFalse);
    lifecycle.beginSave(instance);
    lifecycle.markStaged(instance);
    attachments.accepted(instance);
    lifecycle.saveFailed(instance);
    expect(container.read(draftAttachmentsProvider).added.single.token, isNull);
    expect(
      container.read(draftAttachmentsProvider).added.single.name,
      item.name,
    );
    expect(attachments.remove(instance, item.token!), isFalse);
    lifecycle.beginSave(instance);
    attachments.saved(instance);
    attachments.clear();
    expect(discarded, isEmpty);
  });

  test(
    'new instance releases exactly its prior tokens and rejects old results',
    () {
      final discarded = <String>[];
      final container = ProviderContainer.test(
        overrides: [
          draftAttachmentsProvider.overrideWith(
            () => DraftAttachmentsController(discard: discarded.addAll),
          ),
        ],
      );
      final lifecycle = container.read(draftLifecycleProvider.notifier);
      final attachments = container.read(draftAttachmentsProvider.notifier);
      final old = lifecycle.begin(creating: true);
      attachments.begin(old);
      attachments.add(old, item);
      lifecycle.close();
      final next = lifecycle.begin(creating: true);
      attachments.begin(next);
      expect(discarded, [item.token]);
      expect(attachments.add(old, item), isFalse);
      expect(container.read(draftAttachmentsProvider).added, isEmpty);
      expect(
        () => container.read(draftAttachmentsProvider).removed.add('foreign'),
        throwsUnsupportedError,
      );
    },
  );
}
