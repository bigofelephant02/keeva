import 'package:material_ui/material_ui.dart';

import '../theme/theme.dart';
import 'shared/access_visuals.dart';

/// Animated brand mark overlay that travels from center splash to the heading
/// slot during `UnlockPage`'s intro reveal.
class UnlockSplashMark extends StatelessWidget {
  const UnlockSplashMark({
    super.key,
    required this.box,
    required this.formLogoKey,
    required this.fly,
    required this.still,
    required this.stackKey,
    this.riseOffset = 0,
    this.skipSplashFade = false,
  });

  final BoxConstraints box;
  final GlobalKey formLogoKey;
  final double fly;
  final bool still;

  /// Key of the `Stack` that hosts this overlay. Coordinates are measured in it.
  final GlobalKey stackKey;

  /// Current upward offset of the form. The target logo moves with the form.
  final double riseOffset;

  /// Skip initial opacity/scale fade-in when native splash already displayed
  /// the brand mark (Android Option A seamless takeover).
  final bool skipSplashFade;

  @override
  Widget build(BuildContext context) {
    final start = Rect.fromCenter(
      center: box.biggest.center(Offset.zero),
      width: KBrand.markSplash,
      height: KBrand.markSplash,
    );
    var target = start;
    final logo = formLogoKey.currentContext?.findRenderObject() as RenderBox?;
    final stack = stackKey.currentContext?.findRenderObject() as RenderBox?;
    if (logo != null && logo.hasSize && stack != null && stack.hasSize) {
      target = (logo.localToGlobal(Offset.zero, ancestor: stack) & logo.size)
          .translate(0, -riseOffset);
    }
    final mark = ClipRRect(
      borderRadius: BorderRadius.circular(
        KBrand.markRadiusSplash -
            (KBrand.markRadiusSplash - KRadius.entryDetail) * fly,
      ),
      child: Image.asset(
        kBrandMarkAssetPath,
        fit: BoxFit.cover,
        gaplessPlayback: true,
        excludeFromSemantics: true,
      ),
    );
    return Positioned.fromRect(
      rect: Rect.lerp(start, target, fly)!,
      child: IgnorePointer(
        child: still || skipSplashFade
            ? KeyedSubtree(key: const Key('splash'), child: mark)
            : TweenAnimationBuilder<double>(
                key: const Key('splash'),
                tween: Tween(begin: 0, end: 1),
                duration: KDurations.logoFade,
                curve: Curves.easeOutCubic,
                builder: (context, a, child) => Opacity(
                  opacity: a,
                  child: Transform.scale(
                    scale:
                        KBrand.splashStartScale +
                        (1 - KBrand.splashStartScale) * a,
                    child: child,
                  ),
                ),
                child: mark,
              ),
      ),
    );
  }
}
