import 'package:flutter/material.dart';

import 'tokens.dart';

class KDetailPane extends StatelessWidget {
  const KDetailPane({super.key, required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Align(
    alignment: AlignmentDirectional.topStart,
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: KLayout.entryDetailMax),
      child: ListView(
        padding: EdgeInsets.all(KDesign.of(context).metrics.pageInset),
        children: children,
      ),
    ),
  );
}

/// Keep the title and actions together when they fit, then wrap the actions.
class KDetailHeader extends StatelessWidget {
  const KDetailHeader({
    super.key,
    required this.leading,
    required this.title,
    required this.actions,
    this.subtitle,
    this.selectableTitle = true,
  });

  final Widget leading, actions;
  final String title;
  final String? subtitle;
  final bool selectableTitle;

  @override
  Widget build(BuildContext context) {
    final design = KDesign.of(context);
    final style = design.typography.workspaceEntryHeading;
    return Wrap(
      alignment: WrapAlignment.spaceBetween,
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: KSpace.md,
      runSpacing: KSpace.md,
      children: [
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            leading,
            const SizedBox(width: KSpace.md),
            Flexible(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  if (selectableTitle)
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
        ),
        actions,
      ],
    );
  }
}

/// Related read-only fields share a surface and a single action rail.
class KDetailSection extends StatelessWidget {
  const KDetailSection(this.title, {super.key, required this.children});

  final String title;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final d = KDesign.of(context);
    final border = d.highContrast ? d.border : d.separator;
    return Padding(
      padding: const EdgeInsets.only(bottom: KSpace.xl),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Semantics(
            header: true,
            child: Text(
              title,
              style: d.typography.section.copyWith(color: d.text),
            ),
          ),
          const SizedBox(height: KSpace.md),
          DecoratedBox(
            decoration: BoxDecoration(
              color: d.surface,
              border: Border.all(color: border),
              borderRadius: BorderRadius.circular(KRadius.row),
            ),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (var i = 0; i < children.length; i++) ...[
                  if (i > 0)
                    Padding(
                      padding: const EdgeInsets.symmetric(
                        horizontal: KSpace.lg,
                      ),
                      child: Divider(height: 1, color: border),
                    ),
                  children[i],
                ],
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class KDetailField extends StatelessWidget {
  const KDetailField({
    super.key,
    this.label,
    this.value,
    this.actions = const [],
    this.monospace = false,
  });

  final String? label;
  final Widget? value;
  final List<Widget> actions;
  final bool monospace;

  @override
  Widget build(BuildContext context) {
    final d = KDesign.of(context);
    final name = label;
    final valueStyle = monospace ? d.typography.code : d.typography.body;
    final valueRow = Row(
      children: [
        Expanded(
          child: DefaultTextStyle.merge(
            style: valueStyle.copyWith(color: d.text),
            child: value ?? Text('未填写', style: TextStyle(color: d.secondary)),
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
        vertical: KSpace.sm,
      ),
      child: ConstrainedBox(
        constraints: BoxConstraints(minHeight: d.metrics.target),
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
