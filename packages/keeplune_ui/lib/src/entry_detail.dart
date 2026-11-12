import 'package:flutter/material.dart';

import 'tokens.dart';

class KDetailPane extends StatelessWidget {
  static const contentInset = 20.0;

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
      primary: false,
      key: scrollKey,
      padding: const EdgeInsets.all(contentInset),
      keyboardDismissBehavior: footer == null
          ? ScrollViewKeyboardDismissBehavior.manual
          : ScrollViewKeyboardDismissBehavior.onDrag,
      children: children,
    );
    return Align(
      alignment: AlignmentDirectional.topStart,
      child: ConstrainedBox(
        constraints: BoxConstraints(
          maxWidth: footer == null ? double.infinity : KLayout.editorMax,
        ),
        child: footer == null
            ? scroll
            : Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Expanded(child: scroll),
                  const Divider(
                    height: 1,
                    indent: contentInset,
                    endIndent: contentInset,
                  ),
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
    this.primaryAction,
    this.subtitle,
    this.locationSegments = const [],
    this.selectableTitle = true,
    this.titleEditor,
    this.actionsAboveTitle = false,
  });

  final Widget? leading, titleEditor;
  final Widget actions;
  final Widget? primaryAction;
  final String title;
  final String? subtitle;
  final List<String> locationSegments;
  final bool selectableTitle, actionsAboveTitle;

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
      filled: false,
      contentPadding: EdgeInsets.zero,
      constraints: const BoxConstraints(minHeight: 32),
      border: shape.copyWith(borderSide: BorderSide.none),
      enabledBorder: shape.copyWith(borderSide: BorderSide.none),
      disabledBorder: shape.copyWith(borderSide: BorderSide.none),
      focusedBorder: shape.copyWith(
        borderSide: BorderSide(color: d.onNavigationSelection),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final design = KDesign.of(context);
    final style = design.typography.workspaceEntryHeading.copyWith(
      color: design.text,
    );
    final location = locationSegments.isNotEmpty
        ? locationSegments
        : [if (subtitle case final text?) text];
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
              if (location.isNotEmpty) ...[
                const SizedBox(height: KSpace.labelField),
                Semantics(
                  label: '所在分组',
                  child: Row(
                    children: [
                      ExcludeSemantics(
                        child: Icon(
                          Icons.folder_outlined,
                          size: 14,
                          color: design.secondary,
                        ),
                      ),
                      const SizedBox(width: KSpace.iconLabel),
                      Expanded(
                        child: Text.rich(
                          TextSpan(
                            children: [
                              for (var i = 0; i < location.length; i++) ...[
                                if (i > 0) const TextSpan(text: '  ›  '),
                                TextSpan(
                                  text: location[i],
                                  style: i == location.length - 1
                                      ? const TextStyle(
                                          fontWeight: FontWeight.w500,
                                        )
                                      : null,
                                ),
                              ],
                            ],
                          ),
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: design.typography.workspaceFieldLabel.copyWith(
                            color: design.secondary,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ],
          ),
        ),
      ],
    );
    final primary = primaryAction;
    final headerActions = primary == null
        ? actions
        : Wrap(
            alignment: WrapAlignment.end,
            spacing: KSpace.md,
            runSpacing: KSpace.sm,
            crossAxisAlignment: WrapCrossAlignment.center,
            children: [
              primary,
              DecoratedBox(
                decoration: BoxDecoration(
                  border: Border.all(
                    color: design.highContrast
                        ? design.border
                        : design.separator,
                  ),
                  borderRadius: BorderRadius.circular(KRadius.control),
                ),
                child: actions,
              ),
            ],
          );
    if (actionsAboveTitle && (!design.profile.touch || titleEditor != null)) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Align(
            alignment: AlignmentDirectional.centerEnd,
            child: headerActions,
          ),
          const SizedBox(height: KSpace.md),
          identity,
        ],
      );
    }
    return LayoutBuilder(
      builder: (context, bounds) => bounds.maxWidth >= 360
          ? Row(
              children: [
                Expanded(child: identity),
                const SizedBox(width: KSpace.md),
                headerActions,
              ],
            )
          : Column(
              children: [
                identity,
                const SizedBox(height: KSpace.sm),
                Align(
                  alignment: AlignmentDirectional.centerEnd,
                  child: headerActions,
                ),
              ],
            ),
    );
  }
}

/// Related fields share a surface and a single action rail.
class KDetailSection extends StatelessWidget {
  const KDetailSection(this.title, {super.key, required this.children, this.showTitle = true});

  final String title;
  final bool showTitle;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) {
    final d = KDesign.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: KSpace.lg),
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: d.dark ? d.background : d.surface,
          border: Border.all(color: d.highContrast ? d.border : d.separator),
          borderRadius: BorderRadius.circular(KRadius.row),
        ),
        child: Padding(
          padding: EdgeInsets.only(top: showTitle ? KSpace.md : KSpace.sm, bottom: KSpace.sm),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (showTitle) Padding(
                padding: const EdgeInsets.symmetric(horizontal: KSpace.lg),
                child: Semantics(
                  header: true,
                  child: Text(
                    title,
                    style: d.typography.section.copyWith(color: d.text),
                  ),
                ),
              ),
              if (showTitle) const SizedBox(height: KSpace.sm),
              for (var index = 0; index < children.length; index++) ...[
                if (index > 0)
                  const Divider(height: 1, indent: KSpace.lg, endIndent: KSpace.lg),
                children[index],
              ],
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
                padding: EdgeInsets.zero,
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
      padding: EdgeInsets.symmetric(
        horizontal: KSpace.lg,
        vertical: input == null && !d.profile.touch ? KSpace.xs : _rowInset,
      ),
      child: ConstrainedBox(
        constraints: BoxConstraints(minHeight: d.metrics.fieldHeight),
        child: LayoutBuilder(
          builder: (context, bounds) {
            if (labelText == null) return valueRow;
            final inline =
                input != null &&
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
                      labelText,
                      const SizedBox(height: 2),
                      valueRow,
                    ],
                  );
          },
        ),
      ),
    );
  }
}
