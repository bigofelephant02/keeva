import '../src/rust/api/access.dart';
import '../src/rust/api/remote.dart';
import 'access_feedback.dart';

class RemoteFolderPick {
  const RemoteFolderPick({required this.connection, required this.folderPath});
  final ConnectionSummaryView connection;
  final String folderPath;
}

enum RemotePage { connections, webdav, browser }

enum RemoteBusyKind {
  connectDropbox,
  reauthorizeDropbox,
  submitWebdav,
  reauthorizeWebdav,
  browse,
  openVault,
  recover,
}

class RemoteActionOutcome {
  const RemoteActionOutcome({
    this.closed = false,
    this.clearCredentials = false,
    this.dropboxDisabled = false,
    this.toastMessage,
    this.toastIsError = true,
  });

  final bool closed;
  final bool clearCredentials;
  final bool dropboxDisabled;
  final String? toastMessage;
  final bool toastIsError;
}

typedef RemoteBrowseRefresh = ({
  ConnectionSummaryView connection,
  String folderPath,
});

({
  RemoteErrorView? error,
  bool dropboxDisabled,
  String? toastMessage,
  bool toastIsError,
})
mapRemoteSubmitError(
  RemoteSubmitErrorView submitError, {
  required AccessView access,
  required RemotePage page,
  required bool Function(RemoteErrorView error) isPersistentBrowserError,
}) {
  String? transientToast(RemoteErrorView error) {
    if (page == RemotePage.browser && !isPersistentBrowserError(error)) {
      return remoteErrorText(error);
    }
    return null;
  }

  switch (submitError) {
    case RemoteSubmitErrorView_DropboxDisabled():
      return (
        error: null,
        dropboxDisabled: true,
        toastMessage: null,
        toastIsError: true,
      );
    case RemoteSubmitErrorView_Remote(:final error):
      final toast = transientToast(error);
      return (
        error: toast == null ? error : null,
        dropboxDisabled: false,
        toastMessage: toast,
        toastIsError: true,
      );
    case RemoteSubmitErrorView_AccessIssue(
      :final issue,
      :final unavailableReason,
    ):
      final text = accessToastText(
        issue,
        biometricName(access.biometric),
        unavailableReason: unavailableReason,
      );
      if (text != null) {
        return (
          error: null,
          dropboxDisabled: false,
          toastMessage: text,
          toastIsError: true,
        );
      }
      if (unavailableReason != null) {
        final mapped = remoteErrorForUnavailable(reason: unavailableReason);
        final toast = transientToast(mapped);
        return (
          error: toast == null ? mapped : null,
          dropboxDisabled: false,
          toastMessage: toast,
          toastIsError: true,
        );
      }
      return (
        error: null,
        dropboxDisabled: false,
        toastMessage: null,
        toastIsError: true,
      );
  }
}
