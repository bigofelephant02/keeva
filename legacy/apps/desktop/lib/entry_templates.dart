import 'package:material_ui/material_ui.dart';
import 'package:keeplune_ui/keeplune_ui.dart';

import 'entry_avatar.dart';
import 'src/rust/api.dart' as core;

typedef TemplateField = ({String name, bool protected});

enum EntryTemplate {
  login('登录账号'),
  secureNote('安全笔记'),
  bankCard('银行卡'),
  identity('身份信息'),
  server('服务器/SSH');

  const EntryTemplate(this.label);
  final String label;

  List<TemplateField> get fields => core
      .entryTemplateFields(
        template: switch (this) {
          login => core.BridgeEntryTemplate.login,
          secureNote => core.BridgeEntryTemplate.secureNote,
          bankCard => core.BridgeEntryTemplate.bankCard,
          identity => core.BridgeEntryTemplate.identity,
          server => core.BridgeEntryTemplate.server,
        },
      )
      .map((field) => (name: field.name, protected: field.protected))
      .toList(growable: false);
}

class EntryTemplatePicker extends StatelessWidget {
  const EntryTemplatePicker({super.key});

  @override
  Widget build(BuildContext context) => KAlertDialog(
    title: const Text('新建条目'),
    scrollable: true,
    content: SizedBox(
      width: 320,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          for (final template in EntryTemplate.values)
            KItem(
              key: ValueKey('entry-template-${template.name}'),
              leading: EntryAvatar(
                title: template.label,
                entryType: template.name,
                size: 32,
              ),
              title: Text(template.label),
              trailing: const Icon(Icons.chevron_right, size: 18),
              onTap: () => Navigator.pop(context, template),
            ),
        ],
      ),
    ),
    actions: [
      KTextAction(
        onPressed: () => Navigator.pop(context),
        child: const Text('取消'),
      ),
    ],
  );
}
