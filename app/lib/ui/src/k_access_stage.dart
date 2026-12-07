import 'package:material_ui/material_ui.dart';

import '../../theme/theme.dart';
import 'k_chrome.dart';
import 'k_context.dart';
import 'k_surface.dart';
import 'k_toast.dart';

/// 打开/解锁/新建页自适应容器：桌面居中玻璃卡片，手机全屏边到边流式排版。
class KAccessStage extends StatelessWidget {
  const KAccessStage({
    super.key,
    required this.child,
    this.topBar,
    this.reserveKeyboardToast = false,
    this.reserveTopAction = false,
    this.centerVertically = true,
  });

  final Widget child;
  final Widget? topBar;
  final bool reserveKeyboardToast;
  final bool reserveTopAction;
  final bool centerVertically;

  @override
  Widget build(BuildContext context) {
    final ui = KUi.of(context);
    final compact = MediaQuery.sizeOf(context).width < KBreakpoint.medium;
    final keyboardOpen = View.of(context).viewInsets.bottom > 0;
    final chrome = KWindowChrome.paddingOf(context);
    final keyboardToast = reserveKeyboardToast && ui.touch && keyboardOpen;
    final bottomSafe = keyboardToast
        ? KStatusToast.bottomClearance(context)
        : chrome.bottom;

    if (compact) {
      final horizontal = ui.liquid ? KSpace.lg : KSpace.md;
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (topBar != null)
            Padding(
              padding: EdgeInsets.fromLTRB(
                chrome.left + KSpace.lg,
                KWindowChrome.topBarSpacing(context, fallback: KSpace.sm),
                chrome.right + KSpace.lg,
                KSpace.xs,
              ),
              child: topBar,
            )
          else
            SizedBox(
              height: reserveTopAction
                  ? chrome.top + KSpace.sm + ui.actionExtent + KSpace.sm
                  : chrome.top,
            ),
          Expanded(
            child: LayoutBuilder(
              builder: (context, viewport) => SingleChildScrollView(
                padding: EdgeInsets.fromLTRB(
                  chrome.left + horizontal,
                  keyboardOpen ? KSpace.sm : KSpace.md,
                  chrome.right + horizontal,
                  bottomSafe + KSpace.lg,
                ),
                child: ConstrainedBox(
                  constraints: BoxConstraints(
                    minHeight: (viewport.maxHeight - KSpace.xl).clamp(
                      0.0,
                      double.infinity,
                    ),
                  ),
                  child: Align(
                    alignment: centerVertically
                        ? Alignment.center
                        : Alignment.topCenter,
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(
                        maxWidth: KLayout.authMax,
                      ),
                      child: child,
                    ),
                  ),
                ),
              ),
            ),
          ),
        ],
      );
    }

    final topSafe = reserveTopAction
        ? chrome.top + KSpace.sm + ui.actionExtent + KSpace.sm
        : chrome.top;
    return Padding(
      padding: EdgeInsets.fromLTRB(
        chrome.left,
        topSafe,
        chrome.right,
        bottomSafe,
      ),
      child: Center(
        child: SingleChildScrollView(
          padding: EdgeInsets.all(ui.metrics.pageInset),
          child: KGlassSurface(
            kind: KGlassKind.card,
            child: Padding(
              padding: const EdgeInsets.symmetric(
                horizontal: KLiquid.cardPadH,
                vertical: KLiquid.cardPadV,
              ),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: KLayout.authMax),
                child: child,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
