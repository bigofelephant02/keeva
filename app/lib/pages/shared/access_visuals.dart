import 'package:material_ui/material_ui.dart';

import '../../theme/theme.dart';
import '../../ui/ui.dart';

class AccessHeading extends StatelessWidget {
  const AccessHeading({
    super.key,
    required this.title,
    this.markKey,
    this.showMark = true,
    this.compactKeyboard = false,
  });

  final String title;
  final Key? markKey;
  final bool showMark;
  final bool compactKeyboard;

  @override
  Widget build(BuildContext context) {
    final compact = MediaQuery.sizeOf(context).width < KBreakpoint.medium;
    final markSize = compact ? KBrand.markFormCompact : KBrand.markForm;
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (!compactKeyboard) ...[
          Opacity(
            opacity: showMark ? 1 : 0,
            child: ClipRRect(
              key: markKey,
              borderRadius: BorderRadius.circular(KRadius.entryDetail),
              child: Image.asset(
                'assets/branding/keelune-mark.png',
                width: markSize,
                height: markSize,
              ),
            ),
          ),
          SizedBox(
            height: compact ? KSpace.compactAuthLogoGap : KSpace.authLogoGap,
          ),
        ],
        Text(
          title,
          textAlign: TextAlign.center,
          style: KUi.of(context).style(KTypeTokens.pageTitle),
        ),
      ],
    );
  }
}
