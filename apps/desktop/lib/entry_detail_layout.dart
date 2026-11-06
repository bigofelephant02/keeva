import 'package:flutter/material.dart';
import 'package:keeplune_ui/keeplune_ui.dart';

import 'entry_theme.dart';

const entryDetailCredentialNames = {'UserName', 'Password', 'URL'};

List<Widget> entryDetailCredentials({
  required Widget? Function(String name) field,
  required bool isLogin,
}) {
  final username = field('UserName');
  final password = field('Password');
  final website = field('URL');
  return [
    if (username != null) username,
    if (password != null)
      password
    else if (username != null || isLogin)
      const EntryDetailField(label: '密码'),
    if (website != null) website,
  ];
}

/// A flat reading surface that keeps field actions near their values.
class EntryDetailSurface extends StatelessWidget {
  const EntryDetailSurface({super.key, required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => EntryTheme(
    colorway: KColorway.slateDraft,
    child: Builder(
      builder: (context) => Align(
        alignment: AlignmentDirectional.topStart,
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: KLayout.editorMax),
          child: ListView(
            padding: EdgeInsets.all(KDesign.of(context).metrics.pageInset),
            children: children,
          ),
        ),
      ),
    ),
  );
}

class EntryDetailField extends StatelessWidget {
  const EntryDetailField({
    super.key,
    required this.label,
    this.value,
    this.actions = const [],
    this.sensitive = false,
  });

  final String label;
  final Widget? value;
  final List<Widget> actions;
  final bool sensitive;

  @override
  Widget build(BuildContext context) {
    final design = KDesign.of(context);
    return Padding(
      padding: EdgeInsets.only(
        bottom: design.profile.touch ? KSpace.xl : KSpace.lg,
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(
            label,
            style: design.typography.workspaceFieldLabel.copyWith(
              color: design.secondary,
            ),
          ),
          const SizedBox(height: KSpace.xs),
          Row(
            children: [
              Expanded(
                child: DefaultTextStyle.merge(
                  style: sensitive ? design.typography.code : design.typography.body,
                  child: value ?? Text(
                    '未填写',
                    style: TextStyle(color: design.secondary),
                  ),
                ),
              ),
              if (actions.isNotEmpty) ...[
                const SizedBox(width: KSpace.sm),
                ...actions,
              ],
            ],
          ),
        ],
      ),
    );
  }
}

class EntryDetailModified extends StatelessWidget {
  const EntryDetailModified(this.unixSeconds, {super.key});

  final int? unixSeconds;

  @override
  Widget build(BuildContext context) {
    final seconds = unixSeconds;
    if (seconds == null || seconds.abs() > 8640000000000) {
      return const SizedBox.shrink();
    }
    final modified = DateTime.fromMillisecondsSinceEpoch(
      seconds * 1000,
      isUtc: true,
    ).toLocal();
    final localizations = MaterialLocalizations.of(context);
    final design = KDesign.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Divider(),
        const SizedBox(height: KSpace.md),
        Text(
          '最近修改 · ${localizations.formatShortDate(modified)} '
          '${localizations.formatTimeOfDay(TimeOfDay.fromDateTime(modified))}',
          style: design.typography.workspaceFieldLabel.copyWith(
            color: design.secondary,
          ),
        ),
      ],
    );
  }
}
