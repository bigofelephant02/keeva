import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:keeplune/application/draft_history.dart';
import 'package:keeplune/application/draft_save.dart';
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
  creating: false,
  id: 'synthetic',
  revision: 1,
  initialGroup: 'root',
  initialTags: [],
  rootGroup: 'root',
  attachmentTokens: [],
  removedAttachments: [],
);

void main() {
  test(
    'revocation during validation prevents mutation and disk save',
    () async {
      var current = true;
      final validation = Completer<bool>();
      final calls = <String>[];
      final pending = const DraftSaveCoordinator().run(
        submission: submission(otp: true),
        staged: false,
        isCurrent: () => current,
        validateTotp: (_) => validation.future,
        invoke: (method, _) async {
          calls.add(method);
          return {'dirty': false};
        },
        onStaged: (_) => fail('revoked draft staged'),
      );
      current = false;
      validation.complete(true);
      expect(await pending, DraftSaveResult.revoked);
      expect(calls, isEmpty);
    },
  );

  test('revocation during mutation prevents staging and disk save', () async {
    var current = true;
    final mutation = Completer<Map<String, dynamic>?>();
    final calls = <String>[];
    final pending = const DraftSaveCoordinator().run(
      submission: submission(),
      staged: false,
      isCurrent: () => current,
      validateTotp: (_) async => true,
      invoke: (method, _) {
        calls.add(method);
        return mutation.future;
      },
      onStaged: (_) => fail('revoked draft staged'),
    );
    current = false;
    mutation.complete({'dirty': true});
    expect(await pending, DraftSaveResult.revoked);
    expect(calls, ['edit']);
  });

  test(
    'failed disk save can retry the staged candidate without another mutation',
    () async {
      var staged = false;
      final calls = <String>[];
      Future<DraftSaveResult> run(bool diskSucceeds) =>
          const DraftSaveCoordinator().run(
            submission: submission(),
            staged: staged,
            isCurrent: () => true,
            validateTotp: (_) async => true,
            invoke: (method, _) async {
              calls.add(method);
              return {'dirty': method != 'save' || !diskSucceeds};
            },
            onStaged: (_) => staged = true,
          );
      expect(await run(false), DraftSaveResult.saveUnconfirmed);
      expect(staged, isTrue);
      expect(await run(true), DraftSaveResult.saved);
      expect(calls, ['edit', 'save', 'save']);
    },
  );

  test('revoked disk completion cannot report a saved draft', () async {
    var current = true;
    final disk = Completer<Map<String, dynamic>?>();
    final pending = const DraftSaveCoordinator().run(
      submission: submission(),
      staged: true,
      isCurrent: () => current,
      validateTotp: (_) => throw StateError('staged retry must not validate'),
      invoke: (method, _) {
        expect(method, 'save');
        return disk.future;
      },
      onStaged: (_) => fail('staged retry must not edit'),
    );
    current = false;
    disk.complete({'dirty': false});
    expect(await pending, DraftSaveResult.revoked);
  });
}
