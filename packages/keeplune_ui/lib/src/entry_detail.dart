import 'package:flutter/material.dart';

import 'tokens.dart';

class KDetailPane extends StatelessWidget {
  const KDetailPane({
    super.key,
    required this.children,
    this.footer,
    this.scrollKey,
  });

  final List<Widget> children;
  final Widget? footer;
  final Key? scrollKey;

  @override
  Widget build(BuildContext context) {
    final scroll = ListView(
      key: scrollKey,
      padding: EdgeInsets.all(KDesign.of(context).metrics.pageInset),
      keyboardDismissBehavior: footer == null
          ? ScrollViewKeyboardDismissBehavior.manual
          : ScrollViewKeyboardDismissBehavior.onDrag,
      children: children,
    );
    return Align(
      alignment: AlignmentDirectional.topStart,
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: KLayout.editorMax),
        child: footer == null
            ? scroll
            : Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(child: scroll),
                  const Divider(),
                  footer!,
                ],
              ),
      ),
    );
  }
}

class KDetailHeader extends StatelessWidget {
  const KDetailHeader({
    super.key,
    this.leading,
    required this.title,
    required this.actions,
    this.subtitle,
    this.selectableTitle = true,
    this.titleEditor,
  });

  final Widget? leading, titleEditor;
  final Widget actions;
  final String title;
  final String? subtitle;
  final bool selectableTitle;

  static InputDecoration titleDecoration(BuildContext context, {String? hint}) {
    final d = KDesign.of(context);
    final shape = OutlineInputBorder(
      borderRadius: BorderRadius.circular(KRadius.control),
    );
    return InputDecoration(
      hintText: hint,
      hintStyle: d.typography.workspaceEntryHeading.copyWith(
        color: d.secondary,
      ),
      isDense: true,
      filled: true,
      fillColor: d.navigation,
      contentPadding: const EdgeInsets.symmetric(horizontal: KSpace.md),
      constraints: BoxConstraints(minHeight: d.metrics.fieldHeight),
      enabledBorder: shape.copyWith(borderSide: BorderSide.none),
      focusedBorder: shape.copyWith(
        borderSide: BorderSide(color: d.focus, width: KStroke.focus),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final design = KDesign.of(context);
    final style = design.typography.workspaceEntryHeading.copyWith(
      color: design.text,
    );
    final identity = Row(
      children: [
        if (leading != null) ...[leading!, const SizedBox(width: KSpace.md)],
        Expanded(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (titleEditor != null)
                titleEditor!
              else if (selectableTitle)
                SelectableText(title, style: style)
              else
                Text(title, style: style),
              if (subtitle case final text?) ...[
                const SizedBox(height: KSpace.xs),
                Text(
                  text,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: design.typography.workspaceFieldLabel.copyWith(
                    color: design.secondary,
                  ),
                ),
              ],
            ],
          ),
        ),
      ],
    );
    return LayoutBuilder(
      builder: (context, bounds) => bounds.maxWidth >= 360
          ? Row(
              children: [
                Expanded(child: identity),
                const SizedBox(width: KSpace.md),
                actions,
              ],
            )
          : Column(
              children: [
                identity,
                const SizedBox(height: KSpace.sm),
                Align(
                  alignment: AlignmentDirectional.centerEnd,
                  child: actions,
                ),
              ],
            ),
    );
  }
}

/// Related fields share a surface and a single action rail.
class KDetailSection extends StatelessWidget {
  const KDetailSection(this.title, {super.key, required this.children});

  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final d = KDesign.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: KSpace.lg),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: d.navigation,
          border: d.highContrast ? Border.all(color: d.border) : null,
          borderRadius: BorderRadius.circular(KRadius.dialog),
        ),
        child: Padding(
          padding: const EdgeInsets.only(top: KSpace.lg, bottom: KSpace.md),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: KSpace.lg),
                child: Semantics(
                  header: true,
                  child: Text(
                    title,
                    style: d.typography.section.copyWith(color: d.text),
                  ),
                ),
              ),
              const SizedBox(height: KSpace.sm),
              ...children,
            ],
          ),
        ),
      ),
    );
  }
}

class KDetailField extends StatelessWidget {
  const KDetailField({
    super.key,
    this.label,
    this.value,
    this.input,
    this.actions = const [],
    this.monospace = false,
  }) : assert(value == null || input == null);

  final String? label;
  final Widget? value;
  final Widget? input;
  final List<Widget> actions;
  final bool monospace;
  static const _rowInset = 6.0;

  @override
  Widget build(BuildContext context) {
    final d = KDesign.of(context);
    final name = label;
    final valueStyle = monospace ? d.typography.code : d.typography.body;
    final valueRow = Row(
      children: [
        Expanded(
          child:
              input ??
              Padding(
                padding: const EdgeInsetsDirectional.only(start: KSpace.md),
                child: DefaultTextStyle.merge(
                  style: valueStyle.copyWith(color: d.text),
                  child:
                      value ??
                      Text('未填写', style: TextStyle(color: d.secondary)),
                ),
              ),
        ),
        if (actions.isNotEmpty) ...[
          const SizedBox(width: KSpace.sm),
          ...actions,
        ],
      ],
    );
    final labelText = name == null
        ? null
        : Text(
            name,
            style: d.typography.workspaceFieldLabel.copyWith(
              color: d.secondary,
            ),
          );
    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: KSpace.lg,
        vertical: _rowInset,
      ),
      child: ConstrainedBox(
        constraints: BoxConstraints(minHeight: d.metrics.fieldHeight),
        child: LayoutBuilder(
          builder: (context, bounds) {
            if (labelText == null) return valueRow;
            final inline =
                !d.profile.touch &&
                bounds.maxWidth >= KLayout.detailInlineLabels &&
                MediaQuery.textScalerOf(context).scale(12) <= 16;
            return inline
                ? Row(
                    children: [
                      SizedBox(
                        width: KLayout.detailLabelWidth,
                        child: Padding(
                          padding: const EdgeInsetsDirectional.only(
                            end: KSpace.md,
                          ),
                          child: labelText,
                        ),
                      ),
                      Expanded(child: valueRow),
                    ],
                  )
                : Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      const SizedBox(height: KSpace.xs),
                      labelText,
                      const SizedBox(height: KSpace.xs),
                      valueRow,
                    ],
                  );
          },
        ),
      ),
    );
  }
}
