import 'dart:async';

import 'package:flutter/services.dart';
import 'package:keeplune/bridge/editing_state.dart';
import 'package:keeplune/platform/attachment_staging_access.dart';
import 'package:keeplune/platform/linux_documents.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keeplune/application/draft_attachments.dart';
import 'package:keeplune/application/draft_lifecycle.dart';

const item = DraftAttachment(
  name: 'synthetic.bin',
  bytes: 0,
  token: 'synthetic-token',
);

class _Picker implements AttachmentStagingAccess {
  final result = Completer<Map<String, dynamic>?>();
  final discarded = <String>[];

  @override
  Future<Map<String, dynamic>?> select(BridgeUnlockState session) => result.future;

  @override
  Future<void> discard(String token) async => discarded.add(token);
}

void main() {
  test('Linux picker and discard use the same session and registration', () async {
    TestWidgetsFlutterBinding.ensureInitialized();
    const channel = MethodChannel('test/linux-attachment-input');
    const session = BridgeUnlockState(
      host: 1, handle: 2, epoch: 3, editable: true, selection: 'synthetic',
    );
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final calls = <MethodCall>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return call.method == 'stageDocumentAttachment'
          ? {'name': 'fixture.bin', 'bytes': 0, 'token': 'opaque'}
          : true;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final access = LinuxDocumentAttachmentStagingAccess(
      session: session, writer: 4, registration: 5, channel: channel,
    );
    final attachment = await stageDraftAttachment(
      access: access, session: session, isCurrent: () => true,
    );
    await access.discard(attachment!.token!);
    const identity = {'host': 1, 'handle': 2, 'epoch': 3, 'writer': 4, 'registration': 5};
    expect(calls.map((call) => call.method), ['stageDocumentAttachment', 'discardDocumentAttachment']);
    expect(calls.first.arguments, identity);
    expect(calls.last.arguments, {...identity, 'token': 'opaque'});
  });

  for (final revoked in [false, true]) {
    test('unusable picker result releases its exact token: revoked=$revoked', () async {
      final picker = _Picker();
      var current = true;
      final selection = stageDraftAttachment(
        access: picker,
        session: const BridgeUnlockState(
          host: 1, handle: 2, epoch: 3, editable: true, selection: 'synthetic',
        ),
        isCurrent: () => current,
      );
      current = !revoked;
      picker.result.complete({'name': 'fixture', 'bytes': revoked ? 0 : -1, 'token': 'opaque'});
      if (revoked) {
        expect(await selection, isNull);
      } else {
        await expectLater(selection, throwsA(isA<PlatformException>()));
      }
      expect(picker.discarded, ['opaque']);
    });
  }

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
