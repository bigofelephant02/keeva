import 'package:material_ui/material_ui.dart';

import '../host/effect_host.dart';
import '../src/rust/api/session_views.dart';
import '../src/rust/api/workspace_save.dart';
import '../ui/ui.dart';
import 'access_feedback.dart';
import 'draft_save_feedback.dart';
import 'shared/core_labels.dart';
import 'shared/settings_feedback.dart';
import 'workspace_library_credentials_views.dart';

/// Host-backed credential key-file selection and verification helpers.
class LibraryCredentialBridge {
  const LibraryCredentialBridge({
    required this.host,
    required this.session,
    required this.isMounted,
    required this.onRefresh,
    required this.toastContext,
  });

  final EffectHost host;
  final String session;
  final bool Function() isMounted;
  final VoidCallback onRefresh;
  final BuildContext Function() toastContext;

  Future<LibraryKeyFile?> selectKeyFile(ReplyView reply) async {
    final events = await host.run(reply);
    return switch (saveResult(events)) {
      SaveEventView_CredentialKeyFilePicked(:final selection) => (
        name: fallbackFileName(selection.displayName),
        reference: selection.reference,
      ),
      SaveEventView_CredentialKeyFileFailed(:final issue) => throw issue,
      _ => null,
    };
  }

  Future<void> releaseKeyFile(BigInt reference) async {
    try {
      await host.run(
        workspaceClearCredentialKeyFile(session: session, reference: reference),
      );
    } on DraftSaveIssueView catch (issue) {
      if (isMounted() && issue != DraftSaveIssueView.expired) {
        showToast(
          toastContext(),
          draftSaveIssueText(issue),
          tone: KToastTone.error,
        );
      }
    }
  }

  Future<CredentialSaveResult> finishSave(
    Future<ReplyView> Function() request, {
    bool retry = false,
  }) async {
    try {
      final events = await host.runSave(request());
      if (saveResult(events) is! SaveEventView_CredentialsSaved) {
        throw saveIssue(events);
      }
      return (issue: null, verify: false);
    } on DraftSaveIssueView catch (issue) {
      if (issue == DraftSaveIssueView.readbackUnavailable) {
        await host.notifyChanged();
      }
      final verify =
          issue == DraftSaveIssueView.readbackUnavailable ||
          (retry && issue == DraftSaveIssueView.busy);
      return (
        issue: draftSaveIssueText(
          verify ? DraftSaveIssueView.readbackUnavailable : issue,
        ),
        verify: verify,
      );
    } finally {
      if (isMounted()) onRefresh();
    }
  }

  LibraryCredentialsCallbacks buildCallbacks({
    required void Function({required bool busy, required String? issue})
    onStateChanged,
    required BigInt? Function() pendingCredentialsReadback,
  }) => buildLibraryCredentialsCallbacks(
    onStateChanged: onStateChanged,
    onSaved: () =>
        showToast(toastContext(), '已更新密码与密钥', tone: KToastTone.success),
    onPickKeyFile: () =>
        selectKeyFile(workspacePickCredentialKeyFile(session: session)),
    onGenerateKeyFile: () =>
        selectKeyFile(workspaceGenerateCredentialKeyFile(session: session)),
    onReleaseKeyFile: releaseKeyFile,
    validate: (change) {
      try {
        workspaceValidateCredentials(session: session, change: change);
        return null;
      } on DraftSaveIssueView catch (issue) {
        return draftSaveIssueText(issue);
      }
    },
    submit: (change) => finishSave(() async {
      final req = await workspaceChangeCredentials(
        session: session,
        change: change,
      );
      return req.reply;
    }),
    verify: () {
      final reference = pendingCredentialsReadback();
      if (reference == null) {
        return Future.value((
          issue: draftSaveIssueText(DraftSaveIssueView.expired),
          verify: false,
        ));
      }
      return finishSave(
        () => workspaceRetryCredentialsReadback(
          session: session,
          reference: reference,
        ),
        retry: true,
      );
    },
  );
}
