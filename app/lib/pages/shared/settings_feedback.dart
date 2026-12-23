import 'package:material_ui/material_ui.dart';

import '../../theme/theme.dart';
import '../../ui/ui.dart';

enum LibraryKeyFilePolicy { keep, remove, replace, generate }

enum LibraryFeedbackTone { error, warning, info }

typedef LibraryKeyFile = ({BigInt reference, String name});
typedef CredentialSaveResult = ({String? issue, bool verify});

Widget librarySaveFeedback(
  KUi ui,
  String issue, {
  LibraryFeedbackTone tone = LibraryFeedbackTone.error,
  List<Widget> actions = const [],
}) {
  final noticeTone = switch (tone) {
    LibraryFeedbackTone.error => KNoticeTone.error,
    LibraryFeedbackTone.warning => KNoticeTone.warning,
    LibraryFeedbackTone.info => KNoticeTone.info,
  };
  return KNotice(tone: noticeTone, body: issue, actions: actions);
}

Widget libraryRecoveryAction(KButton button) => Padding(
  padding: const EdgeInsets.only(top: KSpace.sm),
  child: Align(alignment: AlignmentDirectional.centerEnd, child: button),
);
