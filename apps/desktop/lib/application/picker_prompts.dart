/// User-facing text for system pickers. Owned by the UI; the platform only
/// shows what it receives (architecture-boundaries.md: no platform copy).
abstract final class PickerPrompts {
  static const openVault = {'title': '打开密码库', 'message': '选择 KDBX 密码库。'};
  static const createVault = {
    'title': '新建密码库',
    'message': '选择保存位置并填写文件名。现有文件不会被覆盖。',
    ..._saveFields,
  };
  static const _saveFields = {
    'button': '保存',
    'fieldLabel': '文件名：',
    'invalidName': '请输入有效的文件名，不能包含路径分隔符。',
  };
  static const allowVaultFolder = {
    'title': '允许保存密码库',
    'message': '重新选择密码库所在文件夹，以便继续保存。',
  };
  static const addAttachment = {
    'title': '添加附件',
    'message': '选择要随本次编辑保存的文件。大附件会增加密码库体积和保存时间。',
  };
  static const exportAttachment = {
    'title': '导出附件',
    'message': '选择保存位置并填写文件名。导出的附件不再受密码库加密保护。现有文件不会被覆盖。',
    ..._saveFields,
  };
  static const backupFolder = {
    'title': '选择自动备份位置',
    'message': '自动备份将保存在所选文件夹。现有备份会保留在原位置。',
    'button': '使用此文件夹',
  };
  static const totpQrImage = {'title': '选择验证码二维码图片', 'message': ''};
}
