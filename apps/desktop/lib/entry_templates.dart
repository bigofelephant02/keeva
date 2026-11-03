typedef TemplateField = ({String name, bool protected});

enum EntryTemplate {
  login('登录信息'),
  secureNote('安全笔记'),
  bankCard('银行卡'),
  identity('身份信息'),
  server('服务器/SSH');

  const EntryTemplate(this.label);
  final String label;

  List<TemplateField> get fields {
    TemplateField field(String name, {bool protected = false}) =>
        (name: name, protected: protected);

    return switch (this) {
      login => [
        field('Title'),
        field('UserName'),
        field('Password', protected: true),
        field('URL'),
        field('Notes'),
      ],
      secureNote => [field('Title'), field('Notes')],
      bankCard => [
        field('Title'),
        field('持卡人'),
        field('卡号', protected: true),
        field('有效期'),
        field('安全码', protected: true),
        field('Notes'),
      ],
      identity => [
        field('Title'),
        field('姓名'),
        field('证件号码', protected: true),
        field('出生日期'),
        field('Notes'),
      ],
      server => [
        field('Title'),
        field('UserName'),
        field('Password', protected: true),
        field('主机'),
        field('端口'),
        field('私钥', protected: true),
        field('Notes'),
      ],
    };
  }
}
