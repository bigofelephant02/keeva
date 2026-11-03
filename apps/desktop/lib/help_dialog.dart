import 'package:keeplune_ui/keeplune_ui.dart';
import 'package:flutter/material.dart';

class HelpDialog extends StatelessWidget {
  const HelpDialog({super.key});
  @override
  Widget build(BuildContext context) => KAlertDialog(
    title: const Text('使用 Keeplune'),
    content: const SizedBox(
      width: 540,
      child: SingleChildScrollView(
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text('开始使用', style: TextStyle(fontWeight: FontWeight.bold)),
            SizedBox(height: 8),
            Text('新建密码库，或打开已有的 KDBX 4.1 文件。使用主密码解锁。请妥善备份密码库，并保管好主密码。'),
            SizedBox(height: 20),
            Text('管理与使用', style: TextStyle(fontWeight: FontWeight.bold)),
            SizedBox(height: 8),
            Text(
              '左侧选择分组，中间查找条目，右侧查看或编辑详情。搜索会查找全库的标题、用户名、网址和分组名称，不搜索密码。可以生成密码、复制字段、打开网址、增删自定义字段、查看历史、管理附件，以及在回收站恢复条目。',
            ),
            SizedBox(height: 20),
            Text('保存与恢复', style: TextStyle(fontWeight: FontWeight.bold)),
            SizedBox(height: 8),
            Text(
              '应用修改后使用“保存”更新文件，或“另存为”保留副本。锁定前已应用的未保存修改会安全保留，重新打开时可恢复。原文件被其他应用改动时，可以重新载入、保留修改另存或取消，不会自动覆盖外部修改。',
            ),
            SizedBox(height: 12),
            Text(
              '修改解锁凭据后，保存前的原文件仍使用旧凭据，保留的未保存修改使用新凭据。恢复时请使用最后一次设置的凭据。另存成功后会打开锁定的副本，解锁即可继续使用。',
            ),
            SizedBox(height: 20),
            Text('安全与快捷键', style: TextStyle(fontWeight: FontWeight.bold)),
            SizedBox(height: 8),
            Text(
              '默认空闲五分钟后锁定，复制内容三十秒后清理；可在设置中调整。锁屏、睡眠或手动锁定会隐藏内容。导出的附件不再受密码库加密保护，请自行保管。',
            ),
            SizedBox(height: 12),
            Text('⌘N 新建　⌘O 打开　⌘S 保存\n⇧⌘S 另存为　⌘F 搜索　⌘L 锁定\n⌘, 设置　⌘W 关闭窗口'),
          ],
        ),
      ),
    ),
    actions: [
      KPrimaryAction(
        onPressed: () => Navigator.pop(context),
        child: const Text('完成'),
      ),
    ],
  );
}
