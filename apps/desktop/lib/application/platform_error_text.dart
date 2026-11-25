import 'package:flutter/services.dart';

/// User-facing text for platform errors. The platform reports a code and an
/// optional structured `reason` in details; the UI owns every sentence
/// (architecture-boundaries.md: the platform never generates user copy).
abstract final class PlatformErrorText {
  static const _byCode = <String, String>{
    'authorization': '请先授权编辑此密码库',
    'backup_location_unavailable': '暂时无法修改备份位置。',
    'backup_location_unconfirmed': '正在核对备份位置，请稍候重试。',
    'backup_default_unavailable': '无法使用默认备份位置，请重试。',
    'backup_folder_unavailable': '无法使用此备份位置，请重新选择文件夹。',
    'busy': '请等待当前操作完成',
    'cancelled': '操作已取消',
    'closed': '应用已关闭',
    'invalid': '文件选择无效',
    'metadata_invalid': '无法读取旧收藏记录，请重试',
    'metadata_stale': '操作已失效，请重新选择密码库',
    'navigation_unavailable': '无法读取旧浏览位置',
    'preferences': '无法读取应用设置，请重新打开应用。',
    'qr_clipboard': '剪贴板中没有可读取的二维码图片',
    'qr_image': '无法读取唯一二维码，请使用清晰且只包含一个二维码的图片',
    'qr_image_unreadable': '无法取得所选图片，请重新选择',
    'recent_history': '暂时无法释放文件授权。',
    'recovery_unavailable': '无法检查此前保留的修改，请重新打开密码库',
    'stale': '操作已失效，请重试',
    'stale_creation': '创建操作已失效，请重试',
    'stale_vault_switched': '密码库已切换，请重新打开',
    'stale_vault_switched_retry': '密码库已切换，请重新打开后重试',
    'stale_window': '当前窗口已改变，请重试',
    'stale_reopen': '操作已失效，请重新打开密码库',
    'stale_attachment_list': '操作已失效，请重新打开附件列表',
    'stale_unlock': '操作已失效，请重新解锁密码库',
    'stale_unlock_attempt': '解锁操作已失效，请重试',
    'stale_reopen_retry': '请重新打开密码库后重试',
    'stale_recovery_permission': '请重新打开密码库并确认恢复权限',
    'stale_recheck': '请重新检查密码库状态',
    'stale_relock': '请重新解锁密码库',
    'unavailable': '无法完成操作',
    'unavailable_startup': '无法启动，请重新打开应用',
    'window_preferences': '无法读取窗口布局',
    'core_1': '参数无效',
    'core_2': '数据库已关闭，请重新打开',
    'core_3': '数据库已锁定',
    'core_4': '操作已失效，请重试',
    'core_5': '无法用该主密码解锁。请确认主密码和密码库文件；当前版本不支持密钥文件或复合凭据。',
    'core_6': '数据库损坏或格式无效',
    'core_7': '暂不支持此数据库格式',
    'core_9': '数据库超过当前资源限制',
    'core_10': '文件状态已改变，请重新打开',
    'core_11': '未找到数据库',
    'core_12': '密钥文件无效',
    'core_13': '无法写入文件，请检查存储空间与权限',
    'core_14': '发现未完成的文件操作，请重新打开并恢复',
    'core_15': '文件可能已更新，请重新授权并检查保存结果',
    'core_16': '无法创建安全备份，操作未继续。请检查备份位置与磁盘空间后重试',
  };

  static const _byReason = <String, Map<String, String>>{
    'website': {
      'invalidAddress': '请重新选择条目，并确认网址是无登录凭据的 http:// 或 https:// 地址',
      'stale': '密码库已锁定或条目已改变，请重新打开条目',
      'launchFailed': '无法打开网址，请检查默认浏览器设置后重试',
    },
    'file_access': {
      'permissionDenied': '无法访问文件，请重新选择',
      'staleBookmark': '文件访问已失效，请重新选择密码库',
      'resourceLimit': '文件超过当前资源限制',
      'conflict': '文件读取期间发生变化，请重新打开',
      'invalidGrant': '文件访问已失效，请重新选择密码库',
      'notFound': '找不到密码库文件，请重新选择',
      'unavailable': '无法读取所选密码库，请重新选择',
    },
    'cancelled': {'revoked': '打开密码库的操作已取消，请重试'},
  };

  /// Text for a platform error; a platform message is never required.
  static String? of(PlatformException error) {
    final details = error.details;
    final reason = details is Map ? (details['reason'] ?? details['fileReason']) : null;
    if (reason is String) {
      final text = _byReason[error.code]?[reason];
      if (text != null) return text;
    }
    return _byCode[error.code] ?? error.message;
  }
}

/// Channel that fills in UI text for platform errors before callers see them.
class CopyingMethodChannel extends MethodChannel {
  const CopyingMethodChannel(super.name);

  @override
  Future<T?> invokeMethod<T>(String method, [dynamic arguments]) async {
    try {
      return await super.invokeMethod<T>(method, arguments);
    } on PlatformException catch (error) {
      throw PlatformException(
        code: error.code,
        message: error.message ?? PlatformErrorText.of(error),
        details: error.details,
        stacktrace: error.stacktrace,
      );
    }
  }
}
