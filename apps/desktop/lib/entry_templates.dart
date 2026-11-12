import 'src/rust/api.dart' as core;

typedef TemplateField = ({String name, bool protected});

enum EntryTemplate {
  login('登录信息'),
  secureNote('安全笔记'),
  bankCard('银行卡'),
  identity('身份信息'),
  server('服务器/SSH');

  const EntryTemplate(this.label);
  final String label;

  List<TemplateField> get fields => core.entryTemplateFields(
    template: switch (this) {
      login => core.BridgeEntryTemplate.login,
      secureNote => core.BridgeEntryTemplate.secureNote,
      bankCard => core.BridgeEntryTemplate.bankCard,
      identity => core.BridgeEntryTemplate.identity,
      server => core.BridgeEntryTemplate.server,
    },
  ).map((field) => (name: field.name, protected: field.protected)).toList(growable: false);
}
