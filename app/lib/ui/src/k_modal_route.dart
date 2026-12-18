import 'dart:ui' show SemanticsHitTestBehavior;

import 'package:material_ui/material_ui.dart';

import '../../theme/theme.dart';
import 'k_surface.dart';

void removeRouteSafely(Route<dynamic>? route) {
  if (route == null || !route.isActive) return;
  final nav = route.navigator;
  if (nav != null && nav.mounted) nav.removeRoute(route);
}

void scheduleSafeRouteRemoval(Route<dynamic>? route) {
  if (route == null || !route.isActive) return;
  WidgetsBinding.instance.addPostFrameCallback((_) => removeRouteSafely(route));
}

/// Keeps the backdrop in the route barrier, outside content opacity layers.
class KModalRoute<T> extends RawDialogRoute<T> {
  factory KModalRoute({
    required BuildContext context,
    required WidgetBuilder builder,
    CapturedThemes? themes,
    bool barrierDismissible = false,
    String? barrierLabel,
    T? dismissResult,
    Object? scrimTapRegionGroupId,
    bool sheetTransition = false,
    RouteSettings? settings,
    bool? requestFocus,
    Offset? anchorPoint,
    TraversalEdgeBehavior traversalEdgeBehavior =
        TraversalEdgeBehavior.closedLoop,
    bool fullscreenDialog = false,
  }) => KModalRoute._(
    builder: builder,
    themes:
        themes ??
        InheritedTheme.capture(
          from: context,
          to: Navigator.of(context, rootNavigator: true).context,
        ),
    barrierDismissible: barrierDismissible,
    barrierLabel:
        barrierLabel ??
        MaterialLocalizations.of(context).modalBarrierDismissLabel,
    dismissResult: dismissResult,
    scrimTapRegionGroupId: scrimTapRegionGroupId,
    sheetTransition: sheetTransition,
    settings: settings,
    requestFocus: requestFocus,
    anchorPoint: anchorPoint,
    traversalEdgeBehavior: traversalEdgeBehavior,
    fullscreenDialog: fullscreenDialog,
  );

  KModalRoute._({
    required WidgetBuilder builder,
    required CapturedThemes themes,
    required super.barrierDismissible,
    required super.barrierLabel,
    required this.dismissResult,
    required this.scrimTapRegionGroupId,
    required this.sheetTransition,
    super.settings,
    super.requestFocus,
    super.anchorPoint,
    super.traversalEdgeBehavior,
    super.fullscreenDialog,
  }) : _themes = themes,
       super(
         barrierColor: Colors.transparent,
         transitionDuration: KDurations.press,
         pageBuilder: (context, animation, secondaryAnimation) => themes.wrap(
           Semantics(
             hitTestBehavior: SemanticsHitTestBehavior.opaque,
             child: Builder(builder: builder),
           ),
         ),
       );

  final CapturedThemes _themes;
  final T? dismissResult;
  final Object? scrimTapRegionGroupId;
  final bool sheetTransition;

  void _dismiss() {
    final nav = navigator;
    if (isCurrent && nav != null && nav.mounted) {
      nav.maybePop<T>(dismissResult);
    }
  }

  @override
  Widget buildModalBarrier() => _themes.wrap(
    Builder(
      builder: (context) => AnimatedBuilder(
        animation: animation!,
        builder: (context, _) {
          final anim = animation!;
          final progress = MediaQuery.disableAnimationsOf(context)
              ? (anim.isDismissed ? 0.0 : 1.0)
              : Curves.easeOut.transform(anim.value);
          final scrim = KModalScrim(
            progress: progress,
            dismissible: barrierDismissible,
            semanticsLabel: barrierLabel,
            onDismiss: barrierDismissible ? _dismiss : null,
          );
          return scrimTapRegionGroupId == null
              ? scrim
              : TapRegion(groupId: scrimTapRegionGroupId, child: scrim);
        },
      ),
    ),
  );

  @override
  Widget buildTransitions(
    BuildContext context,
    Animation<double> animation,
    Animation<double> secondaryAnimation,
    Widget child,
  ) {
    if (MediaQuery.disableAnimationsOf(context)) return child;
    if (sheetTransition) {
      return SlideTransition(
        position: animation.drive(
          Tween(
            begin: const Offset(0, 1),
            end: Offset.zero,
          ).chain(CurveTween(curve: Curves.easeOutCubic)),
        ),
        child: child,
      );
    }
    return FadeTransition(
      opacity: animation.drive(CurveTween(curve: Curves.easeOut)),
      child: child,
    );
  }
}
