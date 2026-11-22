import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:keeplune/application/draft_history.dart';
import 'package:keeplune/application/draft_save.dart';
import 'package:keeplune/application/accepted_mutation_save.dart';
import 'package:keeplune/application/draft_submission.dart';
import 'package:keeplune/entry_templates.dart';

DraftSubmission submission({bool otp = false}) => DraftSubmission(
  draft: WorkspaceDraft(
    fields: [
      const DraftFieldState(
        name: 'Title',
        protected: false,
        value: 'synthetic',
        original: '',
        removed: false,
        isNew: false,
      ),
      if (otp)
        const DraftFieldState(
          name: 'otp',
          protected: true,
          value: 'otpauth://totp/Synthetic?secret=JBSWY3DPEHPK3PXP',
          original: '',
          removed: false,
          isNew: true,
        ),
    ],
    group: 'root',
    template: EntryTemplate.login,
    tags: [],
  ),
  id: 'synthetic',
  attachmentTokens: [],
  removedAttachments: [],
);

void main() {
  test('a cleanup error after acceptance retries only the recorded revision', () async {
    final receipt = AcceptedMutationSaveCoordinator();
    final saved = <int>[];
    await expectLater(
      receipt.run(
        isCurrent: () => true,
        execute: () async {
          receipt.recordAccepted(12);
          throw UnimplementedError('Synthetic missing grant cleanup');
        },
        save: (revision) async => saved.add(revision),
      ),
      throwsA(isA<UnimplementedError>()),
    );
    expect(saved, isEmpty);
    expect(await receipt.run(
      isCurrent: () => true,
      execute: () async => fail('accepted mutation must not be submitted again'),
      save: (revision) async => saved.add(revision),
    ), isTrue);
    expect(saved, [12]);
  });

  test('revocation during acceptance rejects late publication', () async {
    var current = true;
    final acceptance = Completer<int>();
    final calls = <int>[];
    final pending = const DraftSaveCoordinator().run(
      submission: submission(),
      receipt: AcceptedMutationSaveCoordinator(),
      isCurrent: () => current,
      accept: (_) => acceptance.future,
      save: (n) async {
        calls.add(n);
      },
      onAccepted: (_) => fail('revoked'),
    );
    current = false;
    acceptance.complete(2);
    expect(await pending, DraftSaveResult.revoked);
    expect(calls, isEmpty);
  });
  test('failed save retries exact accepted revision without accepting it again', () async {
    final receipt = AcceptedMutationSaveCoordinator();
    var accepts = 0;
    final saves = <int>[];
    var failSave = true;
    Future<DraftSaveResult> run() => const DraftSaveCoordinator().run(
      submission: submission(),
      receipt: receipt,
      isCurrent: () => true,
      accept: (_) async {
        accepts++;
        return 7;
      },
      save: (n) async {
        saves.add(n);
        if (failSave) throw StateError('disk');
      },
      onAccepted: (_) {},
    );
    await expectLater(run(), throwsStateError);
    expect(receipt.pendingRevision, 7);
    failSave = false;
    expect(await run(), DraftSaveResult.saved);
    expect(accepts, 1);
    expect(saves, [7, 7]);
  });
  test('late saved completion cannot report success', () async {
    var current = true;
    final disk = Completer<void>();
    final receipt = AcceptedMutationSaveCoordinator();
    await receipt.run(
      isCurrent: () => true,
      execute: () async => 4,
      save: (_) async {},
    );
    final pending = const DraftSaveCoordinator().run(
      submission: submission(),
      receipt: receipt,
      isCurrent: () => current,
      accept: (_) => throw StateError('retry'),
      save: (_) => disk.future,
      onAccepted: (_) => fail('retry'),
    );
    current = false;
    disk.complete();
    expect(await pending, DraftSaveResult.revoked);
  });

  test('a revoked draft ignores a late save error', () async {
    var current = true;
    final writing = Completer<void>();
    final disk = Completer<void>();
    final receipt = AcceptedMutationSaveCoordinator();
    final pending = const DraftSaveCoordinator().run(
      submission: submission(),
      receipt: receipt,
      isCurrent: () => current,
      accept: (_) async => 7,
      save: (_) {
        writing.complete();
        return disk.future;
      },
      onAccepted: (_) {},
    );
    await writing.future;
    current = false;
    disk.completeError(StateError('disk'));
    expect(await pending, DraftSaveResult.revoked);
    expect(receipt.pendingRevision, 7);
  });
}
