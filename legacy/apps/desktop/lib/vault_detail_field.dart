import 'package:material_ui/material_ui.dart';
import 'package:keeplune_ui/keeplune_ui.dart';

import 'entry_presentation.dart';
import 'src/rust/api.dart' show sensitiveFieldRevealSeconds;

Duration get entryFieldRevealDuration =>
    Duration(seconds: sensitiveFieldRevealSeconds());

bool showsEntryFieldByDefault(String name, {required bool protected}) =>
    !protected && (name == 'UserName' || name == 'URL');

String entryFieldLabel(String name) =>
    const {
      'Title': '标题',
      'UserName': '用户名',
      'Password': '密码',
      'URL': '网址',
      'Notes': '备注',
    }[name] ??
    name;

KDetailFieldKind entryFieldKind(String name) => switch (name) {
  'UserName' => KDetailFieldKind.username,
  'Password' => KDetailFieldKind.password,
  'URL' => KDetailFieldKind.website,
  'Notes' => KDetailFieldKind.notes,
  _ => KDetailFieldKind.custom,
};

/// Reading and editing keep standard fields in the same order.
List<T> orderedEntryFields<T>(Iterable<T> fields, String Function(T) name) {
  const credentials = ['UserName', 'Password', 'URL'];
  final available = fields
      .where((field) {
        final key = name(field);
        return key != 'Title' && key != 'otp' && !isEntryPresentationField(key);
      })
      .toList(growable: false);
  return [
    for (final key in credentials)
      ...available.where((field) => name(field) == key),
    ...available.where(
      (field) => !credentials.contains(name(field)) && name(field) != 'Notes',
    ),
    ...available.where((field) => name(field) == 'Notes'),
  ];
}

/// Shared reading row. The workspace supplies only authorized field values
/// and the commands available for the current session.
class VaultDetailField extends StatelessWidget {
  const VaultDetailField({
    super.key,
    required this.name,
    required this.protected,
    this.publicValue,
    this.revealedValue,
    this.onToggle,
    this.onOpenWebsite,
    this.onCopy,
    this.showWebsite = false,
  });

  final String name;
  final bool protected, showWebsite;
  String get label => entryFieldLabel(name);
  final String? publicValue, revealedValue;
  final VoidCallback? onToggle, onOpenWebsite, onCopy;

  @override
  Widget build(BuildContext context) => KDetailField(
    label: label,
    kind: entryFieldKind(name),
    monospace: name == 'Password',
    value:
        showsEntryFieldByDefault(name, protected: protected) &&
            publicValue != null
        ? SelectableText(
            publicValue!,
            style: name == 'URL' && showWebsite
                ? TextStyle(
                    color: KDesign.of(context)
                        .palette[KColorRole.onWorkspaceSky],
                  )
                : null,
          )
        : Text(
            revealedValue ??
                (protected && name != 'Notes' ? '••••••••' : '未显示'),
          ),
    actions: [
      if (showWebsite)
        KIconButton(
          key: const Key('open-entry-url'),
          preventRepeat: true,
          tooltip: '打开网址',
          onPressed: onOpenWebsite,
          icon: const Icon(Icons.open_in_new, semanticLabel: '打开网址'),
        ),
      if (!showsEntryFieldByDefault(name, protected: protected))
        KIconButton(
          tooltip: revealedValue == null
              ? '查看'
              : '隐藏（显示后 ${entryFieldRevealDuration.inSeconds} 秒自动隐藏）',
          onPressed: onToggle,
          icon: Icon(
            revealedValue == null
                ? Icons.visibility_outlined
                : Icons.visibility_off_outlined,
            semanticLabel: '${revealedValue == null ? '查看' : '隐藏'}$label',
          ),
        ),
      if (onCopy != null)
        KIconButton(
          preventRepeat: true,
          tooltip: '复制',
          onPressed: onCopy,
          icon: Icon(Icons.copy_outlined, semanticLabel: '复制$label'),
        ),
    ],
  );
}
