import 'package:material_ui/material_ui.dart';

import '../../theme/theme.dart';
import 'k_chrome.dart';
import 'k_context.dart';
import 'k_page_header.dart';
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
      final horizontal = topBar != null
          ? ui.metrics.pageInset
          : ui.metrics.stageInset;
      final topPad = keyboardOpen ? KSpace.sm : KSpace.md;
      final bottomPad = bottomSafe + KSpace.lg;
      Widget buildScrollBody() => LayoutBuilder(
        builder: (context, viewport) {
          final minHeight = (viewport.maxHeight - topPad - bottomPad).clamp(
            0.0,
            double.infinity,
          );
          final aligned = Align(
            alignment: centerVertically
                ? Alignment.center
                : Alignment.topCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: KLayout.authMax),
              child: child,
            ),
          );
          return SingleChildScrollView(
            padding: EdgeInsets.fromLTRB(
              chrome.left + horizontal,
              topPad,
              chrome.right + horizontal,
              bottomPad,
            ),
            child: centerVertically
                ? ConstrainedBox(
                    constraints: BoxConstraints(minHeight: minHeight),
                    child: aligned,
                  )
                : aligned,
          );
        },
      );
      if (topBar != null) {
        return KScrollUnderBar(
          headerPadding: EdgeInsets.fromLTRB(
            chrome.left + horizontal,
            KWindowChrome.topBarSpacing(context, fallback: KSpace.sm),
            chrome.right + horizontal,
            KSpace.xs,
          ),
          header: topBar!,
          body: buildScrollBody(),
        );
      }
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          SizedBox(
            height: reserveTopAction
                ? chrome.top + KSpace.sm + ui.actionExtent + KSpace.sm
                : chrome.top,
          ),
          Expanded(child: buildScrollBody()),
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
