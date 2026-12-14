import '../../src/rust/api/menu.dart';
import '../../src/rust/api/workspace_draft.dart';

/// Localized biometric prompt used when reading interactive keychain secrets.
const kInteractiveKeychainPrompt = '验证身份以解锁密码库';

/// Localized biometric prompt used when enabling biometric keychain storage.
const kEnableBiometricKeychainPrompt = '验证身份以启用快速解锁';

String menuItemLabel(MenuItemActionView action) => switch (action) {
  MenuItemActionView.openMain => '打开主窗口',
  MenuItemActionView.generator => '生成密码',
  MenuItemActionView.lock => '锁定密码库',
  MenuItemActionView.appSettings => '应用设置…',
  MenuItemActionView.quit => '退出 Keelune',
  MenuItemActionView.newVault => '新建密码库',
  MenuItemActionView.openVault => '打开密码库…',
  MenuItemActionView.closeWindow => '关闭窗口',
  MenuItemActionView.newEntry => '新建条目',
  MenuItemActionView.editEntry => '编辑条目',
  MenuItemActionView.recycleEntry => '移入回收站',
  MenuItemActionView.save => '保存',
  MenuItemActionView.vaultSettings => '当前密码库设置…',
  MenuItemActionView.importVault => '导入…',
  MenuItemActionView.exportVault => '导出…',
  MenuItemActionView.search => '搜索密码库',
  MenuItemActionView.toggleSidebar => '切换侧栏',
  MenuItemActionView.undo => '撤销',
  MenuItemActionView.redo => '重做',
  MenuItemActionView.cut => '剪切',
  MenuItemActionView.copy => '拷贝',
  MenuItemActionView.paste => '粘贴',
  MenuItemActionView.delete => '删除',
  MenuItemActionView.selectAll => '全选',
};

String statusTitleLabel(StatusTitleKindView kind, String? vaultName) {
  if (kind == StatusTitleKindView.noVault) return '未选择密码库';
  final status = switch (kind) {
    StatusTitleKindView.noVault => '未选择密码库',
    StatusTitleKindView.locked => '已锁定',
    StatusTitleKindView.unlocked => '已解锁',
    StatusTitleKindView.unlockedReadOnly => '已解锁 · 只读',
  };
  final trimmed = vaultName?.trim();
  final name = (trimmed != null && trimmed.isNotEmpty) ? trimmed : '未命名密码库';
  return '$name · $status';
}

String templateFieldLabel(TemplateFieldKindView kind) => switch (kind) {
  TemplateFieldKindView.title => '标题',
  TemplateFieldKindView.username => '用户名',
  TemplateFieldKindView.password => '密码',
  TemplateFieldKindView.url => '网址',
  TemplateFieldKindView.notes => '备注',
  TemplateFieldKindView.cardholder => '持卡人',
  TemplateFieldKindView.cardNumber => '卡号',
  TemplateFieldKindView.expiryDate => '有效期',
  TemplateFieldKindView.securityCode => '安全码',
  TemplateFieldKindView.fullName => '姓名',
  TemplateFieldKindView.idNumber => '证件号码',
  TemplateFieldKindView.birthDate => '出生日期',
  TemplateFieldKindView.host => '主机',
  TemplateFieldKindView.port => '端口',
  TemplateFieldKindView.privateKey => '私钥',
};

String fallbackVaultName(String? displayName, String? fileName) {
  final name = displayName?.trim();
  if (name != null && name.isNotEmpty) return name;
  final file = fileName?.trim();
  if (file != null && file.isNotEmpty) return file;
  return '未命名密码库';
}

String fallbackFileName(String? name, {String fallback = '未命名文件'}) {
  final trimmed = name?.trim();
  if (trimmed == null || trimmed.isEmpty) return fallback;
  return trimmed;
}

String fallbackSaveName(List<String> extensions) {
  final isLog = extensions.any((ext) => ext.trim().toLowerCase() == 'log');
  return isLog ? 'keelune-diagnostics.log' : '附件';
}
