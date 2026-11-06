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
