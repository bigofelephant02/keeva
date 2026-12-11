import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart'
    show PlatformInt64, PlatformInt64Util;
import 'package:keelune/src/rust/api/session_views.dart';
import 'package:keelune/src/rust/api/workspace_save.dart';

import 'structure_fixture.dart';

class CredentialsFixture extends WorkspaceStructureFixture {
  final generated = <CredentialKeyFileSelectionView>[];
  int generationRequests = 0;
  final picks = <CredentialKeyFileSelectionView>[];
  final released = <BigInt>[];
  final validations =
      <
        ({
          CredentialKeyFileChangeView keyFile,
          BigInt? pickedReference,
          bool hasCurrent,
          bool hasNew,
          bool matchesConfirmation,
        })
      >[];
  final submissions = <(CredentialKeyFileChangeView, BigInt?, bool)>[];
  final preservedPasswords = <bool>[];
  final verifications = <BigInt>[];
  Future<void>? saveBarrier;
  DraftSaveIssueView? nextValidationIssue;
  DraftSaveIssueView? nextSaveIssue;
  DraftSaveIssueView? nextPickerIssue;
  DraftSaveIssueView? nextGenerationIssue;
  final submission = BigInt.from(905);

  void resetCredentials() {
    resetStructure();
    picks.clear();
    generated.clear();
    generationRequests = 0;
    released.clear();
    validations.clear();
    submissions.clear();
    preservedPasswords.clear();
    saveBarrier = null;
    verifications.clear();
    nextValidationIssue = null;
    nextSaveIssue = null;
    nextPickerIssue = null;
    nextGenerationIssue = null;
  }

  ReplyView _outcome(DraftSaveIssueView? issue) => ReplyView(
    changed: false,
    effects: const [],
    events: [
      EventView.save(
        event: issue == null
            ? SaveEventView.credentialsSaved(reference: submission)
            : SaveEventView.failed(issue: issue),
      ),
    ],
  );

  @override
  ReplyView crateApiWorkspaceSaveWorkspacePickCredentialKeyFile({
    required String session,
  }) {
    final issue = nextPickerIssue;
    nextPickerIssue = null;
    return ReplyView(
      changed: false,
      effects: const [],
      events: [
        if (issue != null)
          EventView.save(
            event: SaveEventView.credentialKeyFileFailed(issue: issue),
          )
        else if (picks.isNotEmpty)
          EventView.save(
            event: SaveEventView.credentialKeyFilePicked(
              selection: picks.removeAt(0),
            ),
          ),
      ],
    );
  }

  @override
  ReplyView crateApiWorkspaceSaveWorkspaceGenerateCredentialKeyFile({
    required String session,
  }) {
    generationRequests++;
    final issue = nextGenerationIssue;
    nextGenerationIssue = null;
    return ReplyView(
      changed: false,
      effects: const [],
      events: [
        if (issue != null)
          EventView.save(
            event: SaveEventView.credentialKeyFileFailed(issue: issue),
          )
        else if (generated.isNotEmpty)
          EventView.save(
            event: SaveEventView.credentialKeyFilePicked(
              selection: generated.removeAt(0),
            ),
          ),
      ],
    );
  }

  @override
  ReplyView crateApiWorkspaceSaveWorkspaceClearCredentialKeyFile({
    required String session,
    required BigInt reference,
  }) {
    released.add(reference);
    return const ReplyView(changed: false, effects: [], events: []);
  }

  @override
  String crateApiWorkspaceSaveFormatHistoryCount({PlatformInt64? count}) =>
      count == null || count <= 0 ? '' : count.toString();

  @override
  PlatformInt64 crateApiWorkspaceSaveParseHistoryCount({
    required String input,
  }) {
    final trimmed = input.trim();
    final parsed = BigInt.tryParse(trimmed, radix: 10);
    final max = (BigInt.one << 63) - BigInt.one;
    if (parsed == null || parsed < BigInt.one || parsed > max) {
      throw DraftSaveIssueView.invalidHistoryLimit;
    }
    return PlatformInt64Util.from(parsed.toInt());
  }

  @override
  void crateApiWorkspaceSaveWorkspaceValidateCredentials({
    required String session,
    required CredentialChangeView change,
  }) {
    // Record only structural flags and selection metadata; never store credentials.
    validations.add((
      keyFile: change.keyFile,
      pickedReference: change.pickedReference,
      hasCurrent: change.currentPassword.isNotEmpty,
      hasNew: change.newPassword.isNotEmpty,
      matchesConfirmation: change.newPassword == change.confirmation,
    ));
    if (nextValidationIssue case final issue?) {
      nextValidationIssue = null;
      throw issue;
    }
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
    preservedPasswords.add(
      change.currentPassword.isNotEmpty &&
          change.newPassword.isEmpty &&
          change.confirmation.isEmpty,
    );
    await saveBarrier;
    final issue = nextSaveIssue;
    pendingCredentialsReadback = issue == DraftSaveIssueView.readbackUnavailable
        ? submission
        : null;
    nextSaveIssue = null;
    return CredentialSaveRequestView(
      reference: submission,
      reply: _outcome(issue),
    );
  }

  @override
  Future<ReplyView> crateApiWorkspaceSaveWorkspaceRetryCredentialsReadback({
    required String session,
    required BigInt reference,
  }) async {
    verifications.add(reference);
    pendingCredentialsReadback = null;
    return _outcome(null);
  }
}
