import 'package:keeva/src/rust/api/remote.dart';
// 欢迎页与解锁页的提示文案契约测试。

import 'package:flutter/foundation.dart' show TargetPlatform;
import 'package:flutter_test/flutter_test.dart';
import 'package:keeva/pages/app_shell.dart';
import 'package:keeva/src/rust/api/access.dart';
import 'package:keeva/src/rust/api/session_views.dart';

void main() {
  test('新建失败时按 Rust 给出的密钥文件状态报告保存结果', () {
    const error = OpenErrorView.alreadyExists;
    const name = 'Synthetic.keyx';
    expect(createFailureText(error, null), errorText(error));
    expect(
      createFailureText(
        error,
        const CreatedKeyFileStateView.saved(displayName: name),
      ),
      '${errorText(error)}\n密钥文件「Synthetic.keyx」已保存，不会自动删除',
    );
    expect(
      createFailureText(
        error,
        const CreatedKeyFileStateView.uncertain(displayName: name),
      ),
      '${errorText(error)}\n密钥文件「Synthetic.keyx」可能已创建，请检查目标位置',
    );
  });
  test('打开失败的浮动提示与 H5 一致', () {
    expect(errorText(OpenErrorView.permissionDenied), '没有权限读取所选密码库，请检查文件权限后重试');
    expect(errorText(OpenErrorView.notKdbx), '所选文件不是可读取的密码库');
    expect(errorText(OpenErrorView.corrupted), '密码库文件已损坏，无法读取，请尝试打开备份');
    expect(errorText(OpenErrorView.tooLarge), '密码库超出大小限制');
    expect(errorText(OpenErrorView.resourceLimit), '文件过大或加密强度超出支持范围，请调整后重试');
    expect(errorText(OpenErrorView.notFound), '找不到密码库文件，请确认文件位置后重试');
  });

  test('解锁字段错误与 H5 一致', () {
    expect(
      errorText(OpenErrorView.wrongPassword),
      '主密码或密钥文件不正确，请确认后重试；如均无误，请检查文件是否被修改',
    );
    expect(errorText(OpenErrorView.emptyPassword), '请输入主密码');
  });

  test('解锁时文件失效与密钥文件提示与 H5 一致', () {
    expect(kLostText, '当前密码库已无法访问');
    expect(errorText(OpenErrorView.invalidKeyFile), '密钥文件格式无效，请重新选择');
  });
  test('解锁问题按原因选择浮动提示或字段反馈', () {
    String? toast(
      AccessIssueKind kind, {
      OpenErrorView? open,
      QuickUnlockErrorView? quick,
      String? device,
    }) => accessToastText(
      AccessIssue(
        serial: BigInt.one,
        kind: kind,
        openError: open,
        quickError: quick,
      ),
      device,
    );
    expect(toast(AccessIssueKind.requiresPassword), '验证已通过，但无法打开密码库，请用主密码解锁');
    expect(toast(AccessIssueKind.differentFile), '所选文件与原密码库不一致');
    expect(
      toast(AccessIssueKind.open, open: OpenErrorView.notKdbx),
      errorText(OpenErrorView.notKdbx),
    );
    expect(toast(AccessIssueKind.unavailable), kLostText);
    expect(toast(AccessIssueKind.saveFailed), '无法更新「最近打开」列表');
    expect(toast(AccessIssueKind.password), isNull);
    expect(toast(AccessIssueKind.keyFile), isNull);
    expect(
      toast(AccessIssueKind.quick, quick: QuickUnlockErrorView.cancelled),
      isNull,
    );
    expect(
      toast(AccessIssueKind.quick, quick: QuickUnlockErrorView.invalidated),
      '快速解锁已失效，请用主密码解锁后重新开启',
    );
    expect(
      toast(
        AccessIssueKind.quick,
        quick: QuickUnlockErrorView.unavailable,
        device: 'Touch ID',
      ),
      'Touch ID 暂不可用，请用主密码解锁',
    );
    expect(
      toast(AccessIssueKind.quick, quick: QuickUnlockErrorView.unavailable),
      '快速解锁暂不可用，请用主密码解锁',
    );
    expect(
      toast(
        AccessIssueKind.quick,
        quick: QuickUnlockErrorView.unavailable,
        device: '指纹',
      ),
      '指纹暂不可用，请用主密码解锁',
    );
  });

  test('解锁页显示设备验证方式和密码库名称', () {
    for (final (method, label) in [
      (BiometricMethod.touchId, 'Touch ID'),
      (BiometricMethod.faceId, 'Face ID'),
      (BiometricMethod.windowsHello, 'Windows Hello'),
      (BiometricMethod.fingerprint, '指纹'),
      (BiometricMethod.device, '设备验证'),
      (null, null),
    ]) {
      expect(
        biometricName(method, platform: TargetPlatform.macOS),
        label,
        reason: method?.name,
      );
    }
    for (final (filename, label) in [
      ('vault.2026.kdbx', 'vault.2026.kdbx'),
      ('.kdbx', '.kdbx'),
      ('plain', 'plain'),
    ]) {
      final vault = VaultSummary(
        sourceKind: VaultSourceKindView.local,
        id: 'a',
        displayName: '   ',
        fileName: filename,
        directory: '',
        readOnly: false,
        canRevealInFileManager: true,
      );
      expect(vault.label, label, reason: filename);
    }
  });

  test('生物识别文案中英文空格规则', () {
    expect(quickUnlockActionLabel(BiometricMethod.touchId), '使用 Touch ID 解锁');
    expect(
      quickUnlockActionLabel(
        BiometricMethod.faceId,
        platform: TargetPlatform.macOS,
      ),
      '使用 Face ID 解锁',
    );
    expect(
      biometricName(BiometricMethod.faceId, platform: TargetPlatform.android),
      '人脸识别',
    );
    expect(
      quickUnlockActionLabel(
        BiometricMethod.faceId,
        platform: TargetPlatform.android,
      ),
      '使用人脸识别解锁',
    );
    expect(
      quickUnlockActionLabel(BiometricMethod.windowsHello),
      '使用 Windows Hello 解锁',
    );
    expect(quickUnlockActionLabel(BiometricMethod.fingerprint), '使用指纹解锁');
    expect(quickUnlockActionLabel(BiometricMethod.device), '使用设备验证解锁');
    expect(quickUnlockActionLabel(null), '使用设备验证解锁');

    expect(quickUnlockSwitchTitle(BiometricMethod.touchId), '使用 Touch ID');
    expect(quickUnlockSwitchTitle(BiometricMethod.fingerprint), '使用指纹');
    expect(quickUnlockSwitchTitle(BiometricMethod.device), '使用设备验证');
    expect(quickUnlockSwitchTitle(null), '快速解锁');

    expect(
      quickUnlockUnavailableNotice(BiometricMethod.touchId),
      '当前设备不支持 Touch ID',
    );
    expect(
      quickUnlockUnavailableNotice(BiometricMethod.fingerprint),
      '当前设备不支持指纹',
    );
    expect(quickUnlockUnavailableNotice(null), '当前设备不支持快速解锁');
  });
}
