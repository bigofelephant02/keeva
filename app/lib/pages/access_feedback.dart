import 'package:material_ui/material_ui.dart';

import '../src/rust/api/access.dart';
import '../src/rust/api/session.dart';
import '../src/rust/api/vault.dart';
import '../ui/ui.dart';

/// 共享浮动 Toast：限宽悬浮、替换上一条，不遮挡侧栏底部的锁定。
void showToast(BuildContext context, String text) =>
    KStatusToast.show(context, text);

/// H5 lost：解锁时当前库文件失效的浮动提示。
const kLostText = '当前密码库已无法访问。';

String errorText(OpenErrorView? e) => switch (e) {
  OpenErrorView.wrongPassword => '请检查主密码和密钥文件。密码库文件也可能已更改。',
  OpenErrorView.notKdbx => '所选文件不是可读取的密码库。',
  OpenErrorView.unsupportedVersion => '只支持 KDBX 4.0 和 4.1。',
  OpenErrorView.tooLarge => '所选密码库超过可处理的大小。',
  OpenErrorView.passwordTooLong => '密码太长。',
  OpenErrorView.resourceLimit => '打开此密码库所需资源超过限制。',
  OpenErrorView.corrupted => '密码库文件结构损坏。',
  OpenErrorView.notFound => '找不到这个密码库文件。',
  OpenErrorView.permissionDenied => '没有权限读取所选密码库。',
  OpenErrorView.busy => '正在解锁。',
  OpenErrorView.staleSession => '密码库已锁定。',
  OpenErrorView.noSuchItem => '条目不存在。',
  OpenErrorView.invalidWebsite => '网址无效',
  OpenErrorView.invalidKeyFile => '密钥文件格式无效，请重新选择。',
  OpenErrorView.emptyPassword => '请输入主密码。',
  OpenErrorView.io || null => '读取失败。',
};

/// 锁定原因的浮动提示；null 表示不提示。
String? lockReasonText(LockReasonView? r) => switch (r) {
  LockReasonView.idle => '闲置后已自动锁定。',
  LockReasonView.screenLocked => '锁屏后已自动锁定。',
  LockReasonView.sleep => '睡眠后已自动锁定。',
  LockReasonView.manual || LockReasonView.switched || null => null,
};

/// 当前库失效的说明；原因来自 Rust 的最近记录。
String unavailableText(UnavailableReasonView? r) => switch (r) {
  UnavailableReasonView.notFound => '找不到这个文件。',
  UnavailableReasonView.permissionDenied => '没有访问这个文件的权限。',
  UnavailableReasonView.unreadable || null => '当前文件无法读取。',
};

String? accessToastText(AccessIssue issue, String? biometricName) =>
    switch (issue.kind) {
      AccessIssueKind.requiresPassword => '身份验证已通过，但未能打开密码库。请用主密码解锁。',
      AccessIssueKind.differentFile => '所选文件与原密码库不一致。',
      AccessIssueKind.open => errorText(issue.openError),
      AccessIssueKind.unavailable => kLostText,
      AccessIssueKind.saveFailed => '最近记录未能保存。',
      AccessIssueKind.recovery => switch (issue.recoveryHold) {
        RecoveryHoldView.targetConflict => null,
        RecoveryHoldView.stageUnavailable => '无法读取上次保存的修改。',
        RecoveryHoldView.candidateAuthentication => '无法验证上次保存的修改。',
        _ => '暂时无法完成上次保存。',
      },
      AccessIssueKind.quick => switch (issue.quickError) {
        QuickUnlockErrorView.cancelled => null,
        QuickUnlockErrorView.invalidated => '快速解锁已失效，请用主密码解锁后重新开启。',
        _ => '${biometricName ?? '快速解锁'} 暂不可用，请用主密码解锁。',
      },
      AccessIssueKind.password || AccessIssueKind.keyFile => null,
    };

String? biometricName(BiometricMethod? method) => switch (method) {
  BiometricMethod.touchId => 'Touch ID',
  BiometricMethod.faceId => 'Face ID',
  BiometricMethod.windowsHello => 'Windows Hello',
  BiometricMethod.fingerprint => '指纹',
  BiometricMethod.device => '设备验证',
  null => null,
};

extension VaultLabel on VaultSummary {
  String get label {
    final name = displayName;
    if (name != null && name.trim().isNotEmpty) return name;
    final extension = fileName.lastIndexOf('.');
    return extension > 0 ? fileName.substring(0, extension) : fileName;
  }
}
