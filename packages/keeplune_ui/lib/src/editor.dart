import 'package:material_ui/material_ui.dart';

import 'metrics.dart';
import 'tokens.dart';

/// A quiet surface for one group of related fields.
class KEditorFields extends StatelessWidget {
  const KEditorFields({super.key, this.heading, required this.children});

  final String? heading;
  final List<Widget> children;
  static const inset = KSpace.lg;
  static const groupGap = KSpace.lg;

  static InputDecoration decoration(BuildContext context) {
    final d = KDesign.of(context);
    final shape = OutlineInputBorder(
      borderRadius: BorderRadius.circular(KRadius.controlFor(d.profile)),
    );
    return InputDecoration(
      fillColor: d.input,
      enabledBorder: shape.copyWith(
        borderSide: BorderSide(color: d.highContrast ? d.border : d.separator),
      ),
      focusedBorder: shape.copyWith(
        borderSide: BorderSide(
          color: d.onNavigationSelection,
          width: d.highContrast ? KStroke.focus : KStroke.border,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: KDesign.of(context).navigation,
      borderRadius: BorderRadius.circular(KRadius.dialog),
    ),
    child: Padding(
      padding: const EdgeInsets.fromLTRB(inset, inset, inset, KSpace.xs),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          if (heading case final label?) ...[
            Semantics(
              header: true,
              child: Text(label, style: KDesign.of(context).typography.section),
            ),
            const SizedBox(height: KSpace.md),
          ],
          ...children,
        ],
      ),
    ),
  );
}

/// Editor fields place their actions inside the input outline. Actions remain
/// separate from the input semantics, including when a system editor is used.
class KEditorField extends StatelessWidget {
  const KEditorField({
    super.key,
    this.label,
    required this.child,
    this.actions = const [],
    this.multiline = false,
  });

  final String? label;
  final Widget child;
  final List<Widget> actions;
  final bool multiline;

  static double actionSize(BuildContext context) {
    final d = KDesign.of(context);
    return d.profile.touch ? d.metrics.target : 32;
  }

  @override
  Widget build(BuildContext context) {
    final d = KDesign.of(context);
    final size = actionSize(context);
    final control = actions.isEmpty
        ? child
        : Stack(
            alignment: AlignmentDirectional.centerEnd,
            children: [
              child,
              PositionedDirectional(
                end: KSpace.xs,
                top: multiline ? KSpace.xs : null,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (final action in actions)
                      SizedBox.square(dimension: size, child: action),
                  ],
                ),
              ),
            ],
          );
    final caption = label;
    if (caption == null) return control;
    final text = ExcludeSemantics(
      child: Text(
        caption,
        style: d.typography.workspaceFieldLabel.copyWith(color: d.secondary),
      ),
    );
    return LayoutBuilder(
      builder: (context, bounds) {
        final inline =
            bounds.maxWidth > 420 &&
            MediaQuery.textScalerOf(context).scale(13) <= 17;
        const labelWidth = 88.0;
        return Wrap(
          spacing: KSpace.sm,
          runSpacing: KSpace.xs,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            SizedBox(width: inline ? labelWidth : bounds.maxWidth, child: text),
            SizedBox(
              width: inline
                  ? bounds.maxWidth - labelWidth - KSpace.sm
                  : bounds.maxWidth,
              child: control,
            ),
          ],
        );
      },
    );
  }
}
