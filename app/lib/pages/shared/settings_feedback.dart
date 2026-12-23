import 'package:material_ui/material_ui.dart';

import '../../theme/theme.dart';
import '../../ui/glyphs.dart';
import '../../ui/ui.dart';

enum LibraryKeyFilePolicy { keep, remove, replace, generate }

enum LibraryFeedbackTone { error, warning, info }

typedef LibraryKeyFile = ({BigInt reference, String name});
typedef CredentialSaveResult = ({String? issue, bool verify});

Widget librarySaveFeedback(
  KUi ui,
  String issue, {
  LibraryFeedbackTone tone = LibraryFeedbackTone.error,
}) {
  final (bg, fg, glyph) = switch (tone) {
    LibraryFeedbackTone.error => (
      ui.colors.errorContainer,
      ui.colors.onErrorContainer,
      Glyph.error,
    ),
    LibraryFeedbackTone.warning => (
      ui.colors.orangeC,
      ui.colors.onOrangeC,
      Glyph.error,
    ),
    LibraryFeedbackTone.info => (
      ui.colors.primaryContainer,
      ui.colors.onPrimaryContainer,
      Glyph.info,
    ),
  };
  return Semantics(
    liveRegion: true,
    child: DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(KRadius.notice),
        color: bg,
        border: Border.all(
          color: MediaQuery.highContrastOf(ui.context)
              ? ui.colors.outlineStrong
              : fg.withValues(alpha: KStateOpacity.selectionRim),
        ),
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(
          horizontal: KSpace.md,
          vertical: KSpace.sm,
        ),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          spacing: KSpace.sm,
          children: [
            GlyphIcon(glyph, size: KIconSize.sm, color: fg),
            Expanded(
              child: Text(issue, style: ui.style(ui.type.caption, color: fg)),
            ),
          ],
        ),
      ),
    ),
  );
}

Widget libraryRecoveryAction(KButton button) => Padding(
  padding: const EdgeInsets.only(top: KSpace.sm),
  child: Align(alignment: AlignmentDirectional.centerEnd, child: button),
);
