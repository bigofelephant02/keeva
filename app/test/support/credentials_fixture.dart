import 'package:keelune/src/rust/api/workspace_save.dart';

import 'structure_fixture.dart';

class CredentialsFixture extends WorkspaceStructureFixture {
  final picks = <CredentialKeyFileSelectionView>[];
  final released = <BigInt>[];
  final submissions = <(CredentialKeyFileChangeView, BigInt?, bool)>[];
  final verifications = <BigInt>[];
  DraftSaveIssueView? nextSaveIssue;
  DraftSaveIssueView? nextPickerIssue;
  final submission = BigInt.from(905);

  void resetCredentials() {
    resetStructure();
    picks.clear();
    released.clear();
    submissions.clear();
    verifications.clear();
    nextSaveIssue = null;
    nextPickerIssue = null;
  }

  DraftSaveReplyView _outcome(DraftSaveIssueView? issue) => DraftSaveReplyView(
    effects: const [],
    events: [
      DraftSaveEventView(
        kind: issue == null
            ? DraftSaveEventKindView.credentialsSaved
            : DraftSaveEventKindView.failed,
        issue: issue,
      ),
    ],
  );

  @override
  CredentialPickerReplyView
  crateApiWorkspaceSaveWorkspacePickCredentialKeyFile({
    required String session,
  }) {
    final issue = nextPickerIssue;
    nextPickerIssue = null;
    return CredentialPickerReplyView(
      effects: const [],
      selection: issue == null && picks.isNotEmpty ? picks.removeAt(0) : null,
      issue: issue,
    );
  }

  @override
  CredentialPickerReplyView
  crateApiWorkspaceSaveWorkspaceClearCredentialKeyFile({
    required String session,
    required BigInt reference,
  }) {
    released.add(reference);
    return const CredentialPickerReplyView(effects: []);
  }

  @override
  Future<CredentialSaveRequestView>
  crateApiWorkspaceSaveWorkspaceChangeCredentials({
    required String session,
    required CredentialChangeView change,
  }) async {
    // Record only the selection and whether the required fields were forwarded.
    submissions.add((
      change.keyFile,
      change.pickedReference,
      change.currentPassword.isNotEmpty &&
          change.newPassword.isNotEmpty &&
          change.confirmation == change.newPassword,
    ));
    final issue = nextSaveIssue;
    nextSaveIssue = null;
    return CredentialSaveRequestView(
      reference: submission,
      reply: _outcome(issue),
    );
  }

  @override
  Future<DraftSaveReplyView>
  crateApiWorkspaceSaveWorkspaceRetryCredentialsReadback({
    required String session,
    required BigInt reference,
  }) async {
    verifications.add(reference);
    return _outcome(null);
  }
}
