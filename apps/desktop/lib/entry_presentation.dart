import 'package:flutter/material.dart';

const entryIconField = 'Keeplune.Icon';
const entryTypeField = 'Keeplune.Type';
bool isEntryPresentationField(String name) => name == entryIconField || name == entryTypeField;

const entryIconChoices = <int, (String, IconData)>{
  0: ('默认', Icons.key_rounded),
  1: ('网站', Icons.public_outlined),
  3: ('服务器', Icons.dns_outlined),
  9: ('身份', Icons.badge_outlined),
  10: ('邮件', Icons.alternate_email),
  12: ('文件', Icons.description_outlined),
  26: ('支付', Icons.credit_card_outlined),
  48: ('文件夹', Icons.folder_outlined),
};
IconData? entryIdentitySymbol(int? index) => index == null || index == 0 ? null : entryIconChoices[index]?.$2;
const entryTypeChoices = <String, (String, IconData)>{
  'generic': ('通用条目', Icons.inventory_2_outlined),
  'login': ('登录账号', Icons.key_outlined),
  'secureNote': ('安全笔记', Icons.notes_outlined),
  'bankCard': ('银行卡', Icons.credit_card_outlined),
  'identity': ('身份信息', Icons.badge_outlined),
  'server': ('服务器', Icons.dns_outlined),
};
(String, IconData) entryTypeInfo(String? value) => entryTypeChoices[value] ?? entryTypeChoices['generic']!;
