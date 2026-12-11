import 'package:material_ui/material_ui.dart';

import '../../theme/theme.dart';
import '../../ui/ui.dart';

enum LibraryKeyFilePolicy { keep, remove, replace, generate }

typedef LibraryKeyFile = ({BigInt reference, String name});
typedef CredentialSaveResult = ({String? issue, bool verify});

Widget librarySaveFeedback(KUi ui, String issue) => Semantics(
  liveRegion: true,
  child: DecoratedBox(
    decoration: BoxDecoration(
      borderRadius: BorderRadius.circular(KRadius.notice),
      color: ui.colors.errorContainer,
    ),
    child: Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: KSpace.md,
        vertical: KSpace.sm,
      ),
      child: Text(
        issue,
        style: ui.style(ui.type.caption, color: ui.colors.onErrorContainer),
      ),
    ),
  ),
);

Widget libraryRecoveryAction(KButton button) => Padding(
  padding: const EdgeInsets.only(top: KSpace.sm),
  child: Align(alignment: AlignmentDirectional.centerEnd, child: button),
);
