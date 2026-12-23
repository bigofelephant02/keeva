import 'package:material_ui/material_ui.dart';

class KTooltip extends StatelessWidget {
  const KTooltip({
    super.key,
    required this.message,
    required this.child,
    this.excludeFromSemantics = false,
  });

  final String message;
  final Widget child;
  final bool excludeFromSemantics;

  @override
  Widget build(BuildContext context) {
    if (Overlay.maybeOf(context) == null) return child;
    return Tooltip(
      message: message,
      excludeFromSemantics: excludeFromSemantics,
      child: child,
    );
  }
}
