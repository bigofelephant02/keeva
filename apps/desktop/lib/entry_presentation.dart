import 'package:flutter/material.dart';

const entryIconField = 'Keeplune.Icon';
const entryTypeField = 'Keeplune.Type';
bool isEntryPresentationField(String name) => name == entryIconField || name == entryTypeField;

const entryTypeChoices = <String, (String, IconData)>{
  'generic': ('通用条目', Icons.inventory_2_outlined),
  'login': ('登录信息', Icons.key_outlined),

};
(String, IconData) entryTypeInfo(String? value) => entryTypeChoices[value] ?? entryTypeChoices['generic']!;
