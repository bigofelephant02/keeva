import 'package:flutter/material.dart';

import 'product_controls.dart' show KTextAction, KTooltip;
import 'tokens.dart';

class KDetailPane extends StatelessWidget {
  static const contentInset = 20.0;

  const KDetailPane({
    super.key,
    required this.children,
    this.footer,
    this.scrollKey,
    this.scrollIdentity,
  });

  final List<Widget> children;
  final Widget? footer;
  final Key? scrollKey;
  final Object? scrollIdentity;

  @override
  Widget build(BuildContext context) {
    final list = ListView(
      primary: false,
      key: scrollKey,
      padding: const EdgeInsets.all(contentInset),
      keyboardDismissBehavior: footer == null
          ? ScrollViewKeyboardDismissBehavior.manual
          : ScrollViewKeyboardDismissBehavior.onDrag,
      children: children,
    );
    final scroll = scrollIdentity == null
        ? list
        : KeyedSubtree(key: PageStorageKey(scrollIdentity), child: list);
    return Align(
      alignment: AlignmentDirectional.topStart,
      child: ConstrainedBox(
        constraints: BoxConstraints(maxWidth: KLayout.editorMax),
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
    this.alignedActions = false,
  });

  final Widget? leading, titleEditor;
  final Widget actions;
  final Widget? primaryAction;
  final String title;
  final String? subtitle;
  final List<String> locationSegments;
  final bool selectableTitle, alignedActions;

  static InputDecoration titleDecoration(BuildContext context, {String? hint}) {
    final d = KDesign.of(context);
    return InputDecoration(
      hintText: hint,
      hintStyle: d.typography.workspaceEntryHeading.copyWith(
        color: d.secondary,
      ),
      isDense: true,
      filled: false,
      contentPadding: EdgeInsets.zero,
      constraints: const BoxConstraints(minHeight: 32),
      border: InputBorder.none,
      enabledBorder: InputBorder.none,
      disabledBorder: InputBorder.none,
      focusedBorder: UnderlineInputBorder(
        borderRadius: BorderRadius.zero,
        borderSide: BorderSide(
          color: d.onNavigationSelection,
          width: d.highContrast ? KStroke.focus : KStroke.border,
        ),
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
              ConstrainedBox(
                constraints: const BoxConstraints(minHeight: 32),
                child:
                    titleEditor ??
                    (selectableTitle
                        ? SelectableText(title, style: style)
                        : Text(title, style: style)),
              ),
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
    if (alignedActions) {
      final toolbar = ConstrainedBox(
        constraints: BoxConstraints(minHeight: design.metrics.target + 2),
        child: Align(
          alignment: AlignmentDirectional.centerEnd,
          heightFactor: 1,
          child: headerActions,
        ),
      );
      return LayoutBuilder(
        builder: (context, bounds) {
          if (bounds.maxWidth < 480 ||
              MediaQuery.textScalerOf(context).scale(14) > 18) {
            return Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                toolbar,
                const SizedBox(height: KSpace.sm),
                identity,
              ],
            );
          }
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(child: identity),
              const SizedBox(width: KSpace.sm),
              SizedBox(
                width:
                    design.metrics.buttonMinWidth +
                    2 * design.metrics.target +
                    3 * KSpace.sm,
                child: toolbar,
              ),
            ],
          );
        },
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
  const KDetailSection(
    this.title, {
    super.key,
    required this.children,
    this.showTitle = true,
    this.surfaceColor,
    this.contentPadding,
  });

  final String title;
  final bool showTitle;
  final List<Widget> children;
  final Color? surfaceColor;
  final EdgeInsetsGeometry? contentPadding;

  @override
  Widget build(BuildContext context) {
    final d = KDesign.of(context);
    return Padding(
      padding: const EdgeInsets.only(bottom: KSpace.lg),
      child: Material(
        color: surfaceColor ?? (d.dark ? d.background : d.surface),
        shape: RoundedRectangleBorder(
          side: BorderSide(color: d.highContrast ? d.border : d.separator),
          borderRadius: BorderRadius.circular(KRadius.row),
        ),
        child: Padding(
          padding: contentPadding ??
              EdgeInsets.only(
                top: showTitle ? KSpace.md : KSpace.sm,
                bottom: KSpace.sm,
              ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (showTitle)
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
              if (showTitle) const SizedBox(height: KSpace.sm),
              for (var index = 0; index < children.length; index++) ...[
                if (index > 0)
                  const Divider(
                    height: 1,
                    indent: KSpace.lg,
                    endIndent: KSpace.lg,
                  ),
                children[index],
              ],
            ],
          ),
        ),
      ),
    );
  }
}

enum KDetailFieldKind { username, password, website, notes, custom }

class KDetailField extends StatelessWidget {
  const KDetailField({
    super.key,
    this.label,
    this.kind,
    this.value,
    this.input,
    this.actions = const [],
    this.monospace = false,
  }) : assert(value == null || input == null);

  final String? label;
  final KDetailFieldKind? kind;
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
                padding: const EdgeInsetsDirectional.only(start: KSpace.sm),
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
    final content = Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (labelText != null) ...[
          Padding(
            padding: const EdgeInsetsDirectional.only(start: KSpace.sm),
            child: labelText,
          ),
          const SizedBox(height: 2),
        ],
        ConstrainedBox(
          constraints: BoxConstraints(
            minHeight: kind != null && !d.profile.touch
                ? d.metrics.target
                : d.metrics.fieldHeight,
          ),
          child: valueRow,
        ),
      ],
    );
    final rowKind = kind;
    return Padding(
      padding: const EdgeInsets.symmetric(
        horizontal: KSpace.md,
        vertical: KSpace.sm,
      ),
      child: rowKind == null
          ? content
          : Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                _KDetailFieldMark(kind: rowKind),
                const SizedBox(width: KSpace.sm),
                Expanded(child: content),
              ],
            ),
    );
  }
}

class _KDetailFieldMark extends StatelessWidget {
  const _KDetailFieldMark({required this.kind});

  final KDetailFieldKind kind;

  @override
  Widget build(BuildContext context) {
    final d = KDesign.of(context);
    final (icon, fill, ink) = switch (kind) {
      KDetailFieldKind.username =>
        (Icons.badge_outlined, KColorRole.workspaceSky, KColorRole.onWorkspaceSky),
      KDetailFieldKind.password =>
        (Icons.lock_outline, KColorRole.workspaceRose, KColorRole.onWorkspaceRose),
      KDetailFieldKind.website =>
        (Icons.language, KColorRole.workspaceMint, KColorRole.onWorkspaceMint),
      KDetailFieldKind.notes =>
        (Icons.description_outlined, KColorRole.workspaceAmber, KColorRole.onWorkspaceAmber),
      KDetailFieldKind.custom =>
        (Icons.description_outlined, KColorRole.workspaceActionSurface, KColorRole.secondary),
    };
    return ExcludeSemantics(
      child: Container(
        width: 28,
        height: 28,
        margin: const EdgeInsets.only(top: 5),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: d.palette[fill],
          borderRadius: BorderRadius.circular(8),
        ),
        child: Icon(icon, size: 16, color: d.palette[ink]),
      ),
    );
  }
}

class KEntryFields extends StatelessWidget {
  const KEntryFields({super.key, required this.fields, this.actions});

  final List<Widget> fields;
  final Widget? actions;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.stretch,
    children: [
      ConstrainedBox(
        constraints: BoxConstraints(
          minHeight: KDesign.of(context).profile.touch ? 48 : 40,
        ),
        child: Row(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            Flexible(
              child: Semantics(
                header: true,
                child: Text(
                  '字段',
                  style: KDesign.of(context).typography.section,
                ),
              ),
            ),
            if (actions != null) actions!,
          ],
        ),
      ),
      if (fields.isNotEmpty)
        KDetailSection(
          '字段',
          showTitle: false,
          contentPadding: EdgeInsets.zero,
          surfaceColor: Color.lerp(
            KDesign.of(context).navigation,
            KDesign.of(context).surface,
            .65,
          ),
          children: fields,
        ),
    ],
  );
}

class KEntryMetadata extends StatelessWidget {
  const KEntryMetadata({super.key, required this.group, required this.tags, this.groupLabel = '分组'});

  final Widget group, tags;
  final String groupLabel;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, bounds) {
      final d = KDesign.of(context);
      final controls = [
        for (final (label, control) in [(groupLabel, group), ('标签', tags)])
          Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Text(label, style: d.typography.workspaceFieldLabel),
              const SizedBox(height: KSpace.xs),
              control,
            ],
          ),
      ];
      if (bounds.maxWidth <= 420 ||
          MediaQuery.textScalerOf(context).scale(13) > 17) {
        return Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            controls.first,
            const SizedBox(height: KSpace.sm),
            controls.last,
          ],
        );
      }
      return Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Expanded(child: controls.first),
          const SizedBox(width: KSpace.sm),
          Expanded(child: controls.last),
        ],
      );
    },
  );
}

/// Labels and values in the reading pane wrap as metadata rather than inputs.
class KEntryReadingMetadata extends StatelessWidget {
  const KEntryReadingMetadata({
    super.key,
    required this.group,
    this.groupLabel = '分组',
    this.tags,
  });

  final String group, groupLabel;
  final Widget? tags;

  @override
  Widget build(BuildContext context) {
    final d = KDesign.of(context);
    final text = d.typography.workspaceFieldLabel;
    Widget item(String label, Widget value) => Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.baseline,
      textBaseline: TextBaseline.alphabetic,
      children: [
        Text(label, style: text.copyWith(color: d.secondary)),
        const SizedBox(width: KSpace.sm),
        Flexible(child: value),
      ],
    );
    return Wrap(
      spacing: KDetailPane.contentInset,
      runSpacing: KSpace.sm,
      crossAxisAlignment: WrapCrossAlignment.center,
      children: [
        item(groupLabel, Text(group, style: text.copyWith(color: d.text))),
        if (tags case final tagValues?) item('标签', tagValues),
      ],
    );
  }
}

class KEntryMetadataValue extends StatelessWidget {
  const KEntryMetadataValue(
    this.value, {
    super.key,
    required this.icon,
    this.onPressed,
  });

  final String value;
  final IconData icon;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final d = KDesign.of(context);
    final content = Row(
      children: [
        Icon(icon, size: 16, color: d.secondary),
        const SizedBox(width: KSpace.iconLabel),
        Expanded(
          child: Text(value, maxLines: 1, overflow: TextOverflow.ellipsis),
        ),
        if (onPressed != null) const Icon(Icons.keyboard_arrow_down, size: 18),
      ],
    );
    final side = BorderSide(color: d.highContrast ? d.border : d.separator);
    const padding = EdgeInsets.symmetric(horizontal: KSpace.sm);
    final size = Size(0, d.metrics.fieldHeight);
    return KTooltip(
      message: value,
      child: onPressed != null
          ? KTextAction(
              onPressed: onPressed,
              style: ButtonStyle(
                backgroundColor: WidgetStatePropertyAll(d.input),
                foregroundColor: WidgetStatePropertyAll(d.text),
                side: WidgetStatePropertyAll(side),
                minimumSize: WidgetStatePropertyAll(size),
                padding: const WidgetStatePropertyAll(padding),
              ),
              child: content,
            )
          : Container(
              constraints: BoxConstraints(minHeight: size.height),
              padding: padding,
              decoration: BoxDecoration(
                border: Border.fromBorderSide(side),
                borderRadius: BorderRadius.circular(KRadius.control),
              ),
              child: content,
            ),
    );
  }
}
