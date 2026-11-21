import 'dart:async';

import 'package:flutter/services.dart';
import 'package:keeplune/bridge/editing_state.dart';
import 'package:keeplune/platform/attachment_staging_access.dart';
import 'package:keeplune/platform/linux_documents.dart';
import 'package:keeplune/platform/safe_write_access.dart';
import 'package:keeplune/src/rust/api.dart' show BridgeAttachmentHandoff, BridgeSafeSaveRequest;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keeplune/application/draft_attachments.dart';
import 'package:keeplune/application/draft_lifecycle.dart';
import 'synthetic_macos_host.dart' show coreChannel;

const item = DraftAttachment(
  name: 'synthetic.bin',
  bytes: 0,
  token: 'synthetic-token',
);

class _Picker implements AttachmentStagingAccess {
  @override
  BridgeSafeSaveRequest get request => BridgeSafeSaveRequest(
    hostHandle: BigInt.one, sessionHandle: BigInt.two, epoch: BigInt.from(3),
    writer: BigInt.from(4), registration: BigInt.from(5),
  );

  final result = Completer<Map<String, dynamic>?>();
  final opened = Completer<void>();
  final discarded = <String>[];

  @override
  Future<Map<String, dynamic>?> select() {
    opened.complete();
    return result.future;
  }

  @override
  Future<void> discard(List<String> tokens) async => discarded.addAll(tokens);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const session = BridgeUnlockState(
    host: 1, handle: 2, epoch: 3, editable: true, selection: 'synthetic',
  );

  Object? stagingWriteState(MethodCall call) => switch (call.method) {
    'writeStatus' => null,
    'editingState' => <String, Object>{'authorized': true, 'revision': 0},
    _ => fail('Unexpected call: ${call.method}'),
  };

  MacosSafeWriteAccess stagingWriter(List<String> discarded) {
    const channel = MethodChannel('test/draft-staging-withdrawal');
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'stageAttachment') return item.toMap();
      expect(call.method, 'saveScopeIdentity');
      return {'host': 1, 'handle': 2, 'epoch': 3, 'writer': 4, 'registration': 5};
    });
    messenger.setMockMethodCallHandler(coreChannel, (call) async {
      if (call.method != 'syntheticDiscardStagedAttachments') return stagingWriteState(call);
      discarded.addAll((call.arguments as Map)['tokens'].cast<String>());
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    addTearDown(() => messenger.setMockMethodCallHandler(coreChannel, null));
    return MacosSafeWriteAccess(channel);
  }

  test('Linux picker and discard use the same session and registration', () async {
    const channel = MethodChannel('test/linux-attachment-input');
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final calls = <MethodCall>[];
    messenger.setMockMethodCallHandler(channel, (call) async {
      calls.add(call);
      return call.method == 'stageAttachment'
          ? {'name': 'fixture.bin', 'bytes': 0, 'token': 'opaque'}
          : true;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    messenger.setMockMethodCallHandler(coreChannel, (call) async {
      calls.add(call);
      return null;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(coreChannel, null));
    final scope = SafeWriteScope.fromPlatform(
      session: session, host: 1, handle: 2, epoch: 3, writer: 4, registration: 5,
    );
    final access = ChannelAttachmentStagingAccess(channel, scope.request);
    final attachment = await stageDraftAttachment(
      access: access, isCurrent: () => true, owner: BridgeAttachmentHandoff(),
    );
    await access.discard([attachment!.token!]);
    const identity = {'host': 1, 'handle': 2, 'epoch': 3, 'writer': 4, 'registration': 5};
    expect(calls.map((call) => call.method), ['stageAttachment', 'syntheticDiscardStagedAttachments']);
    expect(calls.first.arguments, identity);
    expect(calls.last.arguments, {'handle': 2, 'epoch': 3, 'tokens': ['opaque']});
  });

  test('retiring the draft before picker delivery opens no panel', () async {
    final picker = _Picker()..result.complete(null);
    var current = true;
    expect(await stageDraftAttachment(
      access: picker,
      owner: BridgeAttachmentHandoff(),
      isCurrent: () {
        if (current) scheduleMicrotask(() => current = false);
        return current;
      },
    ), isNull);
    expect(picker.opened.isCompleted, isFalse);
  });

  for (final revoked in [false, true]) {
    test('unusable picker result releases its exact token: revoked=$revoked', () async {
      final picker = _Picker();
      var current = true;
      final selection = stageDraftAttachment(
        access: picker,
        owner: BridgeAttachmentHandoff(),
        isCurrent: () => current,
      );
      await picker.opened.future;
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

  for (final retire in [false, true]) {
    test('a draft closes only its Linux attachment registration: retire=$retire', () async {
      const channel = MethodChannel('test/draft-attachment-grant');
      final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final registration = Completer<int>();
      final requested = Completer<void>();
      final closed = Completer<void>();
      final calls = <String>[];
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call.method);
        final args = call.arguments as Map;
        expect(args['host'], session.host);
        expect(args['handle'], session.handle);
        expect(args['epoch'], session.epoch);
        expect(args['writer'], 17);
        if (call.method == 'prepareDocumentSaveScope') {
          requested.complete();
          return registration.future;
        }
        expect(call.method, 'closeDocumentSaveScope');
        expect(args['registration'], 29);
        closed.complete();
        return true;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      final container = ProviderContainer.test();
      final lifecycle = container.read(draftLifecycleProvider.notifier);
      final attachments = container.read(draftAttachmentsProvider.notifier);
      final instance = lifecycle.begin(creating: true);
      attachments.begin(instance);
      final writer = LinuxDocumentSafeWriteAccess(
        17,
        channel: channel,
      );
      messenger.setMockMethodCallHandler(coreChannel, (call) async => stagingWriteState(call));
      addTearDown(() => messenger.setMockMethodCallHandler(coreChannel, null));
      final staging = attachments.staging(instance, session, () => writer, revision: 0, isCurrent: () => true);
      await requested.future;
      if (retire) {
        lifecycle.close();
        attachments.clear();
        registration.complete(29);
        expect(await staging, isNull);
      } else {
        registration.complete(29);
        expect(await staging, isNotNull);
        expect(attachments.writer, same(writer));
        expect(await attachments.staging(instance, session, () => fail('writer was already bound'), revision: 0, isCurrent: () => true), isNotNull);
        lifecycle.beginSave(instance);
        lifecycle.markStaged(instance);
        attachments.accepted(instance);
      }
      await closed.future;
      expect(attachments.writer, isNull);
      expect(calls, ['prepareDocumentSaveScope', 'closeDocumentSaveScope']);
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

  test('save failure retains metadata and saved candidates release token ownership', () async {
    final discarded = <String>[];
    final container = ProviderContainer.test();
    final lifecycle = container.read(draftLifecycleProvider.notifier);
    final attachments = container.read(draftAttachmentsProvider.notifier);
    final instance = lifecycle.begin(creating: true);
    attachments.begin(instance);
    await attachments.staging(instance, session, () => stagingWriter(discarded), revision: 0, isCurrent: () => true);
    expect(await attachments.pick(instance, isCurrent: () => true), isTrue);
    expect(await attachments.pick(instance, isCurrent: () => true), isFalse);
    lifecycle.beginSave(instance);
    lifecycle.markStaged(instance);
    attachments.accepted(instance);
    lifecycle.saveFailed(instance);
    expect(container.read(draftAttachmentsProvider).added.single.token, isNull);
    expect(
      container.read(draftAttachmentsProvider).added.single.name,
      item.name,
    );
    expect(
      await attachments.remove(instance, item.token!, isCurrent: () => true),
      isFalse,
    );
    lifecycle.beginSave(instance);
    attachments.saved(instance);
    attachments.clear();
    expect(discarded, isEmpty);
  });

  test(
    'new instance releases exactly its prior tokens and rejects old results',
    () async {
      final discarded = <String>[];
      final container = ProviderContainer.test();
      final lifecycle = container.read(draftLifecycleProvider.notifier);
      final attachments = container.read(draftAttachmentsProvider.notifier);
      final old = lifecycle.begin(creating: true);
      attachments.begin(old);
      await attachments.staging(old, session, () => stagingWriter(discarded), revision: 0, isCurrent: () => true);
      await attachments.pick(old, isCurrent: () => true);
      lifecycle.close();
      final next = lifecycle.begin(creating: true);
      attachments.begin(next);
      await Future<void>.delayed(Duration.zero);
      expect(discarded, [item.token]);
      expect(await attachments.pick(old, isCurrent: () => true), isFalse);
      expect(container.read(draftAttachmentsProvider).added, isEmpty);
      expect(
        () => container.read(draftAttachmentsProvider).removed.add('foreign'),
        throwsUnsupportedError,
      );
    },
  );
}
