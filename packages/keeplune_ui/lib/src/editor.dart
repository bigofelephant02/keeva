import 'package:flutter/material.dart';

import 'metrics.dart';
import 'tokens.dart';

class KEditorHeader extends StatelessWidget {
  const KEditorHeader(this.title, {super.key, this.leading, this.actions});

  final String title;
  final Widget? leading, actions;

  @override
  Widget build(BuildContext context) {
    final d = KDesign.of(context);
    return Padding(
      padding: EdgeInsets.symmetric(
        horizontal: d.metrics.pageInset,
        vertical: KSpace.lg,
      ),
      child: Row(
        children: [
          if (leading != null) ...[leading!, const SizedBox(width: KSpace.md)],
          Expanded(child: Text(title, style: d.typography.title)),
          if (actions != null) ...[const SizedBox(width: KSpace.sm), actions!],
        ],
      ),
    );
  }
}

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
      fillColor: d.surface,
      enabledBorder: shape.copyWith(
        borderSide: BorderSide(color: d.highContrast ? d.border : d.separator),
      ),
      focusedBorder: shape.copyWith(
        borderSide: BorderSide(color: d.focus, width: KStroke.focus),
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

class KEditorFieldRow extends StatelessWidget {
  const KEditorFieldRow({
    super.key,
    required this.label,
    required this.input,
    required this.inline,
  });

  final String? label;
  final Widget input;
  final bool inline;

  static bool usesInlineLabels(BuildContext context, double width) =>
      !KDesign.of(context).profile.touch &&
      width >= KLayout.inlineLabels &&
      MediaQuery.textScalerOf(context).scale(14) <= 20;

  @override
  Widget build(BuildContext context) {
    final d = KDesign.of(context);
    final label = this.label;
    return Padding(
      padding: const EdgeInsets.only(bottom: KSpace.md),
      child: label == null
          ? input
          : Flex(
              direction: inline ? Axis.horizontal : Axis.vertical,
              crossAxisAlignment: inline
                  ? CrossAxisAlignment.start
                  : CrossAxisAlignment.stretch,
              children: [
                SizedBox(
                  width: inline ? KLayout.labelWidth : null,
                  child: Padding(
                    padding: inline
                        ? const EdgeInsetsDirectional.only(
                            top: KSpace.sm,
                            end: KSpace.md,
                          )
                        : const EdgeInsets.only(bottom: KSpace.labelField),
                    child: Text(
                      label,
                      style: d.typography.control.copyWith(color: d.secondary),
                    ),
                  ),
                ),
                Flexible(
                  flex: inline ? 1 : 0,
                  fit: FlexFit.tight,
                  child: input,
                ),
              ],
            ),
    );
  }
}
