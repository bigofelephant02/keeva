import 'package:flutter/material.dart';
import 'package:keeplune_ui/keeplune_ui.dart';

import 'entry_theme.dart';

const entryDetailCredentialNames = {'UserName', 'Password', 'URL'};

Widget? entryDetailCredentials({
  required Widget? Function(String name) field,
  required bool isLogin,
}) {
  final username = field('UserName');
  final password = field('Password');
  final website = field('URL');
  final fields = [
    if (username != null) username,
    if (password != null)
      password
    else if (username != null || isLogin)
      const KDetailField(label: '密码'),
    if (website != null) website,
  ];
  return fields.isEmpty ? null : KDetailSection('登录信息', children: fields);
}

/// The Mac reading layout is shared across all session hosts.
class EntryDetailSections<T> extends StatelessWidget {
  const EntryDetailSections({
    super.key,
    required this.fields,
    required this.nameOf,
    required this.buildField,
    required this.isLogin,
  });

  final Iterable<T> fields;
  final String Function(T) nameOf;
  final Widget Function(T) buildField;
  final bool isLogin;

  @override
  Widget build(BuildContext context) {
    final byName = {for (final field in fields) nameOf(field): field};
    final credentials = entryDetailCredentials(
      field: (name) =>
          byName.containsKey(name) ? buildField(byName[name] as T) : null,
      isLogin: isLogin,
    );
    final extra = [
      for (final entry in byName.entries)
        if (!entryDetailCredentialNames.contains(entry.key) &&
            entry.key != 'Notes')
          buildField(entry.value),
    ];
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (credentials != null) credentials,
        if (extra.isNotEmpty) KDetailSection('其他字段', children: extra),
        if (byName.containsKey('Notes'))
          KDetailSection('备注', children: [buildField(byName['Notes'] as T)]),
      ],
    );
  }
}

class EntryDetailMoreMenu extends StatelessWidget {
  const EntryDetailMoreMenu({
    super.key,
    required this.enabled,
    required this.onSelected,
    required this.itemBuilder,
  });

  final bool enabled;
  final ValueChanged<String> onSelected;
  final PopupMenuItemBuilder<String> itemBuilder;

  @override
  Widget build(BuildContext context) => KMenu<String>(
    key: const Key('entry-more-actions'),
    tooltip: '更多条目操作',
    enabled: enabled,
    icon: const Icon(Icons.more_horiz, semanticLabel: '更多条目操作'),
    onSelected: onSelected,
    itemBuilder: itemBuilder,
  );
}

class EntryDetailSurface extends StatelessWidget {
  const EntryDetailSurface({super.key, required this.children});

  final List<Widget> children;

  @override
  Widget build(BuildContext context) => EntryTheme(
    colorway: KColorway.slateDraft,
    child: KDetailPane(children: children),
  );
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
    return Text(
      '最近修改 · ${localizations.formatShortDate(modified)} '
      '${localizations.formatTimeOfDay(TimeOfDay.fromDateTime(modified))}',
      style: design.typography.workspaceFieldLabel.copyWith(
        color: design.secondary,
      ),
    );
  }
}
