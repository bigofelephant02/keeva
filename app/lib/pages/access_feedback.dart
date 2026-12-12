import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform;
import 'package:material_ui/material_ui.dart';

import '../src/rust/api/access.dart';
import '../src/rust/api/remote.dart';
import '../src/rust/api/session_views.dart';
import '../src/rust/api/vault.dart';
import '../ui/ui.dart';
import 'shared/core_labels.dart';

/// 共享浮动 Toast：限宽悬浮、替换上一条，不遮挡侧栏底部的锁定。
void showToast(
  BuildContext context,
  String text, {
  KToastTone tone = KToastTone.info,
}) => KStatusToast.show(context, text, tone: tone);

String clipboardCopyText(ClipboardSourceView source, ClipboardFieldView field) {
  final label = switch (field) {
    ClipboardFieldView_Username() => '用户名',
    ClipboardFieldView_Password() => '密码',
    ClipboardFieldView_Url() => '网址',
    ClipboardFieldView_Notes() => '备注',
    ClipboardFieldView_Totp() => '验证码',
    ClipboardFieldView_GeneratedPassword() => '候选密码',
    ClipboardFieldView_Custom(:final field0) => '「$field0」',
  };
  return source == ClipboardSourceView.history
      ? '已复制历史版本 · $label'
      : '已复制$label';
}

/// H5 lost：解锁时当前库文件失效的浮动提示。
const kLostText = '当前密码库已无法访问。';

String errorText(OpenErrorView? e) => switch (e) {
  OpenErrorView.wrongPassword => '请检查主密码和密钥文件。密码库文件也可能已更改。',
  OpenErrorView.notKdbx => '所选文件不是可读取的密码库。',
  OpenErrorView.unsupportedVersion => '只支持 KDBX 4.0 和 4.1。',
  OpenErrorView.tooLarge => '所选密码库超过可处理的大小。',
  OpenErrorView.passwordTooLong => '主密码超出长度限制。',
  OpenErrorView.resourceLimit => '打开此密码库所需资源超过限制。',
  OpenErrorView.corrupted => '密码库文件结构损坏。',
  OpenErrorView.notFound => '找不到这个密码库文件。',
  OpenErrorView.permissionDenied => '没有权限读取所选密码库。',
  OpenErrorView.busy => '正在解锁。',
  OpenErrorView.staleSession => '密码库已锁定。',
  OpenErrorView.noSuchItem => '条目不存在。',
  OpenErrorView.invalidWebsite => '网址无效。',
  OpenErrorView.invalidKeyFile => '密钥文件格式无效，请重新选择。',
  OpenErrorView.emptyPassword => '请输入主密码。',
  OpenErrorView.alreadyExists => '文件已存在，请选择新的文件名。',
  OpenErrorView.unsupported => '此位置不支持安全保存。',
  OpenErrorView.outcomeUncertain => '无法确认文件是否已创建。请检查所选位置。',
  OpenErrorView.io || null => '读取失败。',
};

/// 部分发布的状态由 Rust 提供；界面只映射为反馈。
String createFailureText(
  OpenErrorView error,
  CreatedKeyFileStateView? keyFile,
) {
  final detail = switch (keyFile) {
    CreatedKeyFileStateView_Saved(:final displayName) =>
      '密钥文件「${fallbackFileName(displayName)}」已保存。应用未自动删除此文件。',
    CreatedKeyFileStateView_Uncertain(:final displayName) =>
      '密钥文件「${fallbackFileName(displayName)}」可能存在。请检查所选目录。',
    null => null,
  };
  return detail == null ? errorText(error) : '${errorText(error)}\n$detail';
}

/// 锁定原因的浮动提示；null 表示不提示。
String? lockReasonText(LockReasonView? r) => switch (r) {
  LockReasonView.idle => '闲置后已自动锁定。',
  LockReasonView.screenLocked => '锁屏后已自动锁定。',
  LockReasonView.sleep => '睡眠后已自动锁定。',
  LockReasonView.manual || LockReasonView.switched || null => null,
};

/// 当前库的恢复文案；可执行的动作来自 Rust。
({String heading, String description}) unavailableCopy(
  UnavailableReasonView? reason,
) => switch (reason) {
  UnavailableReasonView.permissionDenied => (
    heading: '需要文件访问权限',
    description: 'Keelune 无权读取此密码库。',
  ),
  UnavailableReasonView.notFound => (
    heading: '找不到密码库文件',
    description: '原文件可能已移动或删除。',
  ),
  UnavailableReasonView.authExpired => (
    heading: '需要重新授权',
    description: '连接授权已失效。请重新授权后继续。',
  ),
  UnavailableReasonView.networkUnavailable => (
    heading: '无法连接远端',
    description: '请检查网络连接后重试。',
  ),
  UnavailableReasonView.unreadable ||
  null => (heading: '无法读取密码库', description: '请检查文件位置或连接状态。'),
};

bool _hasAsciiLetter(String value) => RegExp(r'[A-Za-z]').hasMatch(value);

String _spacedNameSuffix(String name) =>
    _hasAsciiLetter(name) ? '$name ' : name;

String _spacedNamePrefix(String name) =>
    _hasAsciiLetter(name) ? ' $name' : name;

String? accessToastText(
  AccessIssue issue,
  String? biometricName, {
  UnavailableReasonView? unavailableReason,
}) => switch (issue.kind) {
  AccessIssueKind.requiresPassword => '身份验证已通过，但未能打开密码库。请用主密码解锁。',
  AccessIssueKind.differentFile => '所选文件与原密码库不一致。',
  AccessIssueKind.open => errorText(issue.openError),
  AccessIssueKind.unavailable => switch (unavailableReason) {
    UnavailableReasonView.authExpired ||
    UnavailableReasonView.networkUnavailable => null,
    _ => kLostText,
  },
  AccessIssueKind.saveFailed => '最近记录未能保存。',
  AccessIssueKind.quick => switch (issue.quickError) {
    QuickUnlockErrorView.cancelled => null,
    QuickUnlockErrorView.invalidated => '快速解锁已失效，请用主密码解锁后重新开启。',
    _ => '${_spacedNameSuffix(biometricName ?? '快速解锁')}暂不可用，请用主密码解锁。',
  },
  AccessIssueKind.password || AccessIssueKind.keyFile => null,
};

String? biometricName(BiometricMethod? method, {TargetPlatform? platform}) =>
    switch (method) {
      BiometricMethod.touchId => 'Touch ID',
      BiometricMethod.faceId =>
        (platform ?? defaultTargetPlatform) == TargetPlatform.android
            ? '人脸识别'
            : 'Face ID',
      BiometricMethod.windowsHello => 'Windows Hello',
      BiometricMethod.fingerprint => '指纹',
      BiometricMethod.device => '设备验证',
      null => null,
    };

String quickUnlockActionLabel(
  BiometricMethod? method, {
  TargetPlatform? platform,
}) {
  final name = biometricName(method, platform: platform) ?? '设备验证';
  return _hasAsciiLetter(name) ? '使用 $name 解锁' : '使用$name解锁';
}

String quickUnlockSwitchTitle(
  BiometricMethod? method, {
  TargetPlatform? platform,
}) {
  final name = biometricName(method, platform: platform);
  return name == null ? '快速解锁' : '使用${_spacedNamePrefix(name)}';
}

String quickUnlockUnavailableNotice(
  BiometricMethod? method, {
  TargetPlatform? platform,
}) {
  final name = biometricName(method, platform: platform);
  return name == null ? '此设备不能使用快速解锁。' : '此设备不能使用${_spacedNamePrefix(name)}。';
}

/// Maps quick-unlock enrollment errors to localized user notices; returns null on cancel.
String? quickUnlockEnableNotice(
  QuickUnlockErrorView error,
  BiometricMethod? method,
) => switch (error) {
  QuickUnlockErrorView.cancelled => null,
  QuickUnlockErrorView.unavailable => quickUnlockUnavailableNotice(method),
  QuickUnlockErrorView.notAvailable => '请先用主密码解锁。',
  QuickUnlockErrorView.busy => '正在更新快速解锁，请稍候。',
  QuickUnlockErrorView.invalidated => '快速解锁已失效，请重新开启。',
  QuickUnlockErrorView.failed => '未能开启快速解锁。',
};

extension VaultLabel on VaultSummary {
  String get label => fallbackVaultName(displayName, fileName);
}

/// Remote operation errors use Core's reason, never inferred network state.
String remoteErrorText(RemoteErrorView error) => switch (error) {
  RemoteErrorView.invalidUrl => '请输入有效的 HTTPS 地址。',
  RemoteErrorView.insecureTransport => '连接只支持 HTTPS 地址。',
  RemoteErrorView.authExpired => '连接授权已失效。请重新授权。',
  RemoteErrorView.networkUnavailable => '无法连接远端。请检查网络后重试。',
  RemoteErrorView.dropboxNotConfigured => 'Dropbox 未配置 App Key，无法启动系统授权。',
  RemoteErrorView.busy => '连接正在使用。请结束当前操作后重试。',
  RemoteErrorView.tlsFailed => '无法建立安全连接。请检查服务器证书。',
  RemoteErrorView.invalidPath => '远端路径无效。',
  RemoteErrorView.invalidResponse => '远端返回了无法读取的数据。',
  RemoteErrorView.tooLarge => '远端数据超过可处理的大小。',
  RemoteErrorView.invalidConnection => '连接信息无效。',
  RemoteErrorView.notStarted => '远端操作尚未启动。',
  RemoteErrorView.keychain => '无法保存或读取连接凭据。',
  RemoteErrorView.storage => '无法保存或读取本机连接。',
  RemoteErrorView.notFound => '找不到远端文件。',
  RemoteErrorView.unsupported => '此远端操作尚不受支持。',
};
