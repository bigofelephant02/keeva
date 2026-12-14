import 'dart:ui' show AppLifecycleState;

import 'package:flutter_test/flutter_test.dart';
import 'package:keelune/pages/shared/core_labels.dart';
import 'package:keelune/pages/shared/totp_preview_card.dart';
import 'package:keelune/src/rust/api/menu.dart';
import 'package:keelune/src/rust/api/workspace_draft.dart';

void main() {
  group('core_labels', () {
    test('maps every MenuItemActionView to exact existing Chinese label', () {
      expect(menuItemLabel(MenuItemActionView.openMain), '打开主窗口');
      expect(menuItemLabel(MenuItemActionView.generator), '生成密码');
      expect(menuItemLabel(MenuItemActionView.lock), '锁定密码库');
      expect(menuItemLabel(MenuItemActionView.appSettings), '应用设置…');
      expect(menuItemLabel(MenuItemActionView.quit), '退出 Keelune');
      expect(menuItemLabel(MenuItemActionView.newVault), '新建密码库');
      expect(menuItemLabel(MenuItemActionView.openVault), '打开密码库…');
      expect(menuItemLabel(MenuItemActionView.closeWindow), '关闭窗口');
      expect(menuItemLabel(MenuItemActionView.newEntry), '新建条目');
      expect(menuItemLabel(MenuItemActionView.editEntry), '编辑条目');
      expect(menuItemLabel(MenuItemActionView.recycleEntry), '移入回收站');
      expect(menuItemLabel(MenuItemActionView.save), '保存');
      expect(menuItemLabel(MenuItemActionView.vaultSettings), '当前密码库设置…');
      expect(menuItemLabel(MenuItemActionView.search), '搜索密码库');
      expect(menuItemLabel(MenuItemActionView.toggleSidebar), '切换侧栏');
      expect(menuItemLabel(MenuItemActionView.undo), '撤销');
      expect(menuItemLabel(MenuItemActionView.redo), '重做');
      expect(menuItemLabel(MenuItemActionView.cut), '剪切');
      expect(menuItemLabel(MenuItemActionView.copy), '拷贝');
      expect(menuItemLabel(MenuItemActionView.paste), '粘贴');
      expect(menuItemLabel(MenuItemActionView.delete), '删除');
      expect(menuItemLabel(MenuItemActionView.selectAll), '全选');
      for (final action in MenuItemActionView.values) {
        expect(menuItemLabel(action), isNotEmpty);
      }
    });

    test('maps statusTitleLabel including missing vault name fallback', () {
      expect(statusTitleLabel(StatusTitleKindView.noVault, null), '未选择密码库');
      expect(statusTitleLabel(StatusTitleKindView.noVault, 'Work'), '未选择密码库');
      expect(
        statusTitleLabel(StatusTitleKindView.locked, 'Work'),
        'Work · 已锁定',
      );
      expect(
        statusTitleLabel(StatusTitleKindView.unlocked, 'Work'),
        'Work · 已解锁',
      );
      expect(
        statusTitleLabel(StatusTitleKindView.unlockedReadOnly, 'Work'),
        'Work · 已解锁 · 只读',
      );
      expect(
        statusTitleLabel(StatusTitleKindView.locked, null),
        '未命名密码库 · 已锁定',
      );
      expect(
        statusTitleLabel(StatusTitleKindView.unlockedReadOnly, '   '),
        '未命名密码库 · 已解锁 · 只读',
      );
    });

    test('maps all TemplateFieldKindView values', () {
      expect(templateFieldLabel(TemplateFieldKindView.title), '标题');
      expect(templateFieldLabel(TemplateFieldKindView.username), '用户名');
      expect(templateFieldLabel(TemplateFieldKindView.password), '密码');
      expect(templateFieldLabel(TemplateFieldKindView.url), '网址');
      expect(templateFieldLabel(TemplateFieldKindView.notes), '备注');
      expect(templateFieldLabel(TemplateFieldKindView.cardholder), '持卡人');
      expect(templateFieldLabel(TemplateFieldKindView.cardNumber), '卡号');
      expect(templateFieldLabel(TemplateFieldKindView.expiryDate), '有效期');
      expect(templateFieldLabel(TemplateFieldKindView.securityCode), '安全码');
      expect(templateFieldLabel(TemplateFieldKindView.fullName), '姓名');
      expect(templateFieldLabel(TemplateFieldKindView.idNumber), '证件号码');
      expect(templateFieldLabel(TemplateFieldKindView.birthDate), '出生日期');
      expect(templateFieldLabel(TemplateFieldKindView.host), '主机');
      expect(templateFieldLabel(TemplateFieldKindView.port), '端口');
      expect(templateFieldLabel(TemplateFieldKindView.privateKey), '私钥');
      for (final kind in TemplateFieldKindView.values) {
        expect(templateFieldLabel(kind), isNotEmpty);
      }
    });

    test('handles vault, file, prompt, and save name fallbacks', () {
      expect(kInteractiveKeychainPrompt, '验证身份以解锁密码库');
      expect(kEnableBiometricKeychainPrompt, '验证身份以启用快速解锁');
      expect(fallbackVaultName('工作库', 'work.kdbx'), '工作库');
      expect(fallbackVaultName('  ', 'work.kdbx'), 'work.kdbx');
      expect(fallbackVaultName(null, '  '), '未命名密码库');
      expect(fallbackVaultName(null, null), '未命名密码库');

      expect(fallbackFileName('secret.keyx'), 'secret.keyx');
      expect(fallbackFileName('   '), '未命名文件');
      expect(fallbackFileName(null, fallback: '默认'), '默认');

      expect(fallbackSaveName(const ['log']), 'keelune-diagnostics.log');
      expect(fallbackSaveName(const ['LOG']), 'keelune-diagnostics.log');
      expect(fallbackSaveName(const []), '附件');
      expect(fallbackSaveName(const ['txt']), '附件');
    });
  });

  group('totp_preview_card shared helpers', () {
    test('formatTotpCode and totpRemainingSeconds match card behavior', () {
      expect(formatTotpCode('123456', remainingMs: 5000), '123 456');
      expect(formatTotpCode('12345678'), '1234 5678');
      expect(formatTotpCode('123456', remainingMs: 0), '—');
      expect(formatTotpCode('123456', remainingMs: -1), '—');
      expect(formatTotpCode(null, remainingMs: 5000), '—');
      expect(formatTotpCode('', remainingMs: 5000), '—');

      expect(totpRemainingSeconds(0), 0);
      expect(totpRemainingSeconds(-500), 0);
      expect(totpRemainingSeconds(1), 1);
      expect(totpRemainingSeconds(1000), 1);
      expect(totpRemainingSeconds(1001), 2);
      expect(totpRemainingSeconds(29500), 30);
    });

    test('TotpCountdownController ticks with injectable clock and fires onExpired', () async {
      var now = DateTime.fromMillisecondsSinceEpoch(10_000);
      var expiredCount = 0;
      var tickCount = 0;
      final controller = TotpCountdownController(
        now: () => now,
        onExpired: () => expiredCount++,
      );
      controller.addListener(() => tickCount++);

      // Target is 25ms ahead: timer fires in ~25ms and reports remaining <= 0.
      controller.update(10_025);
      expect(controller.remainingMs, 25);
      expect(controller.remainingSeconds, 1);

      now = DateTime.fromMillisecondsSinceEpoch(10_030);
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(expiredCount, greaterThanOrEqualTo(1));
      expect(tickCount, greaterThanOrEqualTo(2));

      // Pause and resume lifecycle handling.
      final beforePauseExpired = expiredCount;
      controller.handleLifecycleState(AppLifecycleState.paused);
      controller.handleLifecycleState(
        AppLifecycleState.resumed,
        refreshOnResume: true,
      );
      expect(expiredCount, beforePauseExpired + 1);

      controller.stop();
      expect(controller.isActive, isFalse);
      controller.dispose();
    });
  });
}
