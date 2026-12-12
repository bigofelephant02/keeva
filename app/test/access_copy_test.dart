import 'package:keelune/src/rust/api/remote.dart';
// 欢迎页与解锁页的提示文案，对齐 H5 access-view（design/keelune-review.html）。

import 'package:flutter/foundation.dart' show TargetPlatform;
import 'package:flutter_test/flutter_test.dart';
import 'package:keelune/pages/app_shell.dart';
import 'package:keelune/src/rust/api/access.dart';
import 'package:keelune/src/rust/api/session_views.dart';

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
      '${errorText(error)}\n密钥文件「Synthetic.keyx」已保存。应用未自动删除此文件。',
    );
    expect(
      createFailureText(
        error,
        const CreatedKeyFileStateView.uncertain(displayName: name),
      ),
      '${errorText(error)}\n密钥文件「Synthetic.keyx」可能存在。请检查所选目录。',
    );
  });
  test('打开失败的浮动提示与 H5 一致', () {
    expect(errorText(OpenErrorView.permissionDenied), '没有权限读取所选密码库。');
    expect(errorText(OpenErrorView.notKdbx), '所选文件不是可读取的密码库。');
    expect(errorText(OpenErrorView.corrupted), '密码库文件结构损坏。');
    expect(errorText(OpenErrorView.tooLarge), '所选密码库超过可处理的大小。');
    expect(errorText(OpenErrorView.resourceLimit), '打开此密码库所需资源超过限制。');
    expect(errorText(OpenErrorView.notFound), '找不到这个密码库文件。');
  });

  test('解锁字段错误与 H5 一致', () {
    expect(errorText(OpenErrorView.wrongPassword), '请检查主密码和密钥文件。密码库文件也可能已更改。');
    expect(errorText(OpenErrorView.emptyPassword), '请输入主密码。');
  });

  test('解锁时文件失效与密钥文件提示与 H5 一致', () {
    expect(kLostText, '当前密码库已无法访问。');
    expect(errorText(OpenErrorView.invalidKeyFile), '密钥文件格式无效，请重新选择。');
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
    expect(
      toast(AccessIssueKind.requiresPassword),
      '身份验证已通过，但未能打开密码库。请用主密码解锁。',
    );
    expect(toast(AccessIssueKind.differentFile), '所选文件与原密码库不一致。');
    expect(
      toast(AccessIssueKind.open, open: OpenErrorView.notKdbx),
      errorText(OpenErrorView.notKdbx),
    );
    expect(toast(AccessIssueKind.unavailable), kLostText);
    expect(toast(AccessIssueKind.saveFailed), '最近记录未能保存。');
    expect(toast(AccessIssueKind.password), isNull);
    expect(toast(AccessIssueKind.keyFile), isNull);
    expect(
      toast(AccessIssueKind.quick, quick: QuickUnlockErrorView.cancelled),
      isNull,
    );
    expect(
      toast(AccessIssueKind.quick, quick: QuickUnlockErrorView.invalidated),
      '快速解锁已失效，请用主密码解锁后重新开启。',
    );
    expect(
      toast(
        AccessIssueKind.quick,
        quick: QuickUnlockErrorView.unavailable,
        device: 'Touch ID',
      ),
      'Touch ID 暂不可用，请用主密码解锁。',
    );
    expect(
      toast(AccessIssueKind.quick, quick: QuickUnlockErrorView.unavailable),
      '快速解锁暂不可用，请用主密码解锁。',
    );
    expect(
      toast(
        AccessIssueKind.quick,
        quick: QuickUnlockErrorView.unavailable,
        device: '指纹',
      ),
      '指纹暂不可用，请用主密码解锁。',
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
      '此设备不能使用 Touch ID。',
    );
    expect(
      quickUnlockUnavailableNotice(BiometricMethod.fingerprint),
      '此设备不能使用指纹。',
    );
    expect(quickUnlockUnavailableNotice(null), '此设备不能使用快速解锁。');
  });
}
