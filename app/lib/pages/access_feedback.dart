import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform;
import 'package:material_ui/material_ui.dart';

import '../src/rust/api/access.dart';
import '../src/rust/api/remote.dart';
import '../src/rust/api/session_views.dart';
import '../src/rust/api/vault.dart';
import '../ui/ui.dart';
import 'shared/core_labels.dart';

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

const kLostText = '当前密码库已无法访问';

String errorText(OpenErrorView? e) => switch (e) {
  OpenErrorView.wrongPassword => '主密码或密钥文件不正确，请确认后重试；如均无误，请检查文件是否被修改',
  OpenErrorView.notKdbx => '所选文件不是可读取的密码库',
  OpenErrorView.unsupportedVersion => '只支持 KDBX 4.0 和 4.1',
  OpenErrorView.tooLarge => '密码库超出大小限制',
  OpenErrorView.passwordTooLong => '主密码超出长度限制',
  OpenErrorView.resourceLimit => '文件过大或加密强度超出支持范围，请调整后重试',
  OpenErrorView.corrupted => '密码库文件已损坏，无法读取，请尝试打开备份',
  OpenErrorView.notFound => '找不到密码库文件，请确认文件位置后重试',
  OpenErrorView.permissionDenied => '没有权限读取所选密码库，请检查文件权限后重试',
  OpenErrorView.busy => '正在处理中，请稍候重试',
  OpenErrorView.staleSession => '密码库已锁定，请重新解锁',
  OpenErrorView.noSuchItem => '条目不存在',
  OpenErrorView.invalidWebsite => '网址无效，请检查格式后重试',
  OpenErrorView.invalidKeyFile => '密钥文件格式无效，请重新选择',
  OpenErrorView.emptyPassword => '请输入主密码',
  OpenErrorView.alreadyExists => '文件已存在，请更换文件名',
  OpenErrorView.unsupported => '当前位置不支持保存',
  OpenErrorView.outcomeUncertain => '无法确认是否已创建，请检查目标位置',
  OpenErrorView.io || null => '读取密码库失败，请检查文件状态后重试',
};

String keyFileOpenErrorText(OpenErrorView? e) => switch (e) {
  OpenErrorView.invalidKeyFile => '密钥文件格式无效，请重新选择',
  OpenErrorView.notFound => '找不到密钥文件，请确认文件位置后重新选择',
  OpenErrorView.permissionDenied => '没有权限读取密钥文件，请检查文件权限或重新选择',
  OpenErrorView.tooLarge || OpenErrorView.resourceLimit => '密钥文件过大，请确认所选文件是否正确',
  OpenErrorView.busy => '正在处理中，请稍候重试',
  _ => '无法读取密钥文件，请重新选择',
};

String createFailureText(
  OpenErrorView error,
  CreatedKeyFileStateView? keyFile,
) {
  final detail = switch (keyFile) {
    CreatedKeyFileStateView_Saved(:final displayName) =>
      '密钥文件「${fallbackFileName(displayName)}」已保存，不会自动删除',
    CreatedKeyFileStateView_Uncertain(:final displayName) =>
      '密钥文件「${fallbackFileName(displayName)}」可能已创建，请检查目标位置',
    null => null,
  };
  return detail == null ? errorText(error) : '${errorText(error)}\n$detail';
}

String? lockReasonText(LockReasonView? r) => switch (r) {
  LockReasonView.idle => '闲置已自动锁定',
  LockReasonView.screenLocked => '锁屏已自动锁定',
  LockReasonView.sleep => '睡眠已自动锁定',
  LockReasonView.manual || LockReasonView.switched || null => null,
};

({String heading, String description}) unavailableCopy(
  UnavailableReasonView? reason,
) => switch (reason) {
  UnavailableReasonView.permissionDenied => (
    heading: '需要文件访问权限',
    description: 'Keeva 无权读取此密码库',
  ),
  UnavailableReasonView.notFound => (
    heading: '找不到密码库文件',
    description: '原文件可能已移动或删除',
  ),
  UnavailableReasonView.authExpired => (
    heading: '需要重新授权',
    description: '连接授权已失效，请重新授权',
  ),
  UnavailableReasonView.networkUnavailable => (
    heading: '无法连接远端',
    description: '请检查网络连接后重试',
  ),
  UnavailableReasonView.unreadable ||
  null => (heading: '无法读取密码库', description: '请检查文件位置或连接状态'),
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
  AccessIssueKind.requiresPassword => '验证已通过，但无法打开密码库，请用主密码解锁',
  AccessIssueKind.differentFile => '所选文件与原密码库不一致',
  AccessIssueKind.open => errorText(issue.openError),
  AccessIssueKind.unavailable => switch (unavailableReason) {
    UnavailableReasonView.authExpired ||
    UnavailableReasonView.networkUnavailable => null,
    _ => kLostText,
  },
  AccessIssueKind.saveFailed => '无法更新「最近打开」列表',
  AccessIssueKind.quick => switch (issue.quickError) {
    QuickUnlockErrorView.cancelled => null,
    QuickUnlockErrorView.invalidated => '快速解锁已失效，请用主密码解锁后重新开启',
    _ => '${_spacedNameSuffix(biometricName ?? '快速解锁')}暂不可用，请用主密码解锁',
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
  return name == null ? '当前设备不支持快速解锁' : '当前设备不支持${_spacedNamePrefix(name)}';
}

String? quickUnlockEnableNotice(
  QuickUnlockErrorView error,
  BiometricMethod? method,
) => switch (error) {
  QuickUnlockErrorView.cancelled => null,
  QuickUnlockErrorView.unavailable => quickUnlockUnavailableNotice(method),
  QuickUnlockErrorView.notAvailable => '请先用主密码解锁',
  QuickUnlockErrorView.busy => '正在更新快速解锁，请稍候',
  QuickUnlockErrorView.invalidated => '快速解锁已失效，请重新开启',
  QuickUnlockErrorView.failed => '开启快速解锁失败，请稍后重试',
};

extension VaultLabel on VaultSummary {
  String get label => fallbackVaultName(displayName, fileName);
}

String remoteErrorText(RemoteErrorView error) => switch (error) {
  RemoteErrorView.invalidUrl => '请输入有效的 HTTPS 地址',
  RemoteErrorView.insecureTransport => '连接只支持 HTTPS 地址',
  RemoteErrorView.authExpired => '连接授权已失效，请重新授权',
  RemoteErrorView.networkUnavailable => '无法连接远端，请检查网络后重试',
  RemoteErrorView.dropboxNotConfigured => '当前版本未启用 Dropbox 授权，无法连接',
  RemoteErrorView.busy => '连接正在使用，请稍后重试',
  RemoteErrorView.tlsFailed => '无法建立安全连接，请检查服务器证书',
  RemoteErrorView.invalidPath => '远端路径无效',
  RemoteErrorView.invalidResponse => '远端返回了无法读取的数据',
  RemoteErrorView.tooLarge => '远端数据超出大小限制',
  RemoteErrorView.invalidConnection => '连接信息无效，请检查后重试',
  RemoteErrorView.notStarted => '操作尚未开始，请重试',
  RemoteErrorView.keychain => '无法保存或读取连接凭据',
  RemoteErrorView.storage => '无法保存或读取连接设置',
  RemoteErrorView.notFound => '找不到远端文件',
  RemoteErrorView.unsupported => '当前连接不支持此操作',
};
