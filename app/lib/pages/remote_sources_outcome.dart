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

/// UI action result emitted by controller operations that drive navigation or
/// transient error presentation without duplicating Core business state.
class RemoteActionOutcome {
  const RemoteActionOutcome({
    this.closed = false,
    this.clearCredentials = false,
    this.toastMessage,
    this.toastIsError = true,
  });

  final bool closed;
  final bool clearCredentials;
  final String? toastMessage;
  final bool toastIsError;
}

typedef RemoteBrowseRefresh = ({
  ConnectionSummaryView connection,
  String folderPath,
});

({RemoteErrorView? error, String? toastMessage, bool toastIsError})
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
        toastMessage: '请先在设置中配置 Dropbox App Key。',
        toastIsError: true,
      );
    case RemoteSubmitErrorView_Remote(:final error):
      return (
        error: error,
        toastMessage: transientToast(error),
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
        return (error: null, toastMessage: text, toastIsError: true);
      }
      if (unavailableReason != null) {
        final mapped = remoteErrorForUnavailable(reason: unavailableReason);
        return (
          error: mapped,
          toastMessage: transientToast(mapped),
          toastIsError: true,
        );
      }
      return (error: null, toastMessage: null, toastIsError: true);
  }
}
