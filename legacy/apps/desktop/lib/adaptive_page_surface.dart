import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';

/// The surface paints behind system bars; only interactive content is inset.
/// Scaffold owns IME resizing, so no second viewInsets padding is added.
class AdaptivePageSurface extends StatelessWidget {
  const AdaptivePageSurface({
    super.key,
    required this.color,
    required this.child,
    this.appBar,
    this.bottomNotice,
  });
  final Color color;
  final Widget child;
  final Widget? bottomNotice;
  final PreferredSizeWidget? appBar;
  @override
  Widget build(BuildContext context) {
    final dark = ThemeData.estimateBrightnessForColor(color) == Brightness.dark;
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle(
        statusBarColor: Colors.transparent,
        systemNavigationBarColor: Colors.transparent,
        systemNavigationBarDividerColor: Colors.transparent,
        statusBarIconBrightness: dark ? Brightness.light : Brightness.dark,
        statusBarBrightness: dark ? Brightness.dark : Brightness.light,
        systemNavigationBarIconBrightness: dark
            ? Brightness.light
            : Brightness.dark,
        systemStatusBarContrastEnforced: false,
        systemNavigationBarContrastEnforced: false,
      ),
      child: Scaffold(
        backgroundColor: color,
        appBar: appBar,
        resizeToAvoidBottomInset: true,
        body: SafeArea(
          child: Stack(
            fit: StackFit.expand,
            children: [
              child,
              if (bottomNotice case final notice?)
                Positioned(left: 15, right: 15, bottom: 10, child: notice),
            ],
          ),
        ),
      ),
    );
  }
}
