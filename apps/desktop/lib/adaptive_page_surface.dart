import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// The surface paints behind system bars; only interactive content is inset.
/// Scaffold owns IME resizing, so no second viewInsets padding is added.
class AdaptivePageSurface extends StatelessWidget {
  const AdaptivePageSurface({
    super.key,
    required this.color,
    required this.child,
  });
  final Color color;
  final Widget child;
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
        resizeToAvoidBottomInset: true,
        body: SafeArea(child: child),
      ),
    );
  }
}
