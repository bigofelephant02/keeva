import 'package:keeva/src/rust/api/remote.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keeva/pages/create_vault.dart';
import 'package:keeva/pages/unlock_page.dart';
import 'package:keeva/pages/vault_info_panel.dart';
import 'package:keeva/src/rust/api/access.dart';
import 'package:keeva/theme/theme.dart';
import 'package:material_ui/material_ui.dart';

Future<void> _mount(
  WidgetTester t,
  Widget child, {
  Size size = const Size(900, 850),
}) async {
  t.view
    ..devicePixelRatio = 1
    ..physicalSize = size;
  addTearDown(t.view.reset);
  await t.pumpWidget(
    MaterialApp(
      theme: keevaTheme(brightness: Brightness.light)
          .copyWith(platform: TargetPlatform.macOS),
      home: Scaffold(body: child),
    ),
  );
  await t.pumpAndSettle();
}

void main() {
  testWidgets('窄窗缩小欢迎标志及标题间距', (t) async {
    final page = UnlockPage(
      view: const AccessView(
        phase: AccessPhase.welcome,
        recent: [],
        actions: [],
        autoQuickUnlockReady: false,
      ),
      onIntent: (_) {},
      onCreate: () {},
    );
    Rect mark() => t.getRect(find.byType(Image));
    double titleGap() => t.getRect(find.text('Keeva')).top - mark().bottom;
    await _mount(t, page);
    final desktopMark = mark();
    final desktopGap = titleGap();
    final title = t.getRect(find.text('Keeva'));
    final open = t.getRect(find.byKey(const Key('open')));
    expect(open.top - title.bottom, closeTo(KSpace.welcomeActionGap, 1));
    t.view.physicalSize = const Size(390, 850);
    await t.pumpAndSettle();
    expect(mark().width, lessThan(desktopMark.width));
    expect(titleGap(), lessThan(desktopGap));
  });

  testWidgets('新建库提示更靠近提交按钮', (t) async {
    await _mount(t, CreateVaultForm(onCancel: () {}));
    Rect bounds(String key) => t.getRect(find.byKey(Key(key)));
    final notice = bounds('create-notice');
    final submit = bounds('create-submit');
    final noticeGap = submit.top - notice.bottom;
    final actionGap = bounds('create-cancel').top - submit.bottom;
    expect(noticeGap, lessThan(notice.height));
    expect(actionGap, lessThan(noticeGap));
  });

  VaultSummary longVault(String name) => VaultSummary(
    sourceKind: VaultSourceKindView.local,
    id: 'fixture',
    displayName: name,
    fileName: 'fixture.kdbx',
    directory: '/synthetic',
    readOnly: false,
    canRevealInFileManager: true,
  );

  testWidgets('桌面库信息浮层不重复库名，也没有关闭按钮', (t) async {
    final name = List.filled(12, '合成示例').join();
    await _mount(
      t,
      VaultInfoPanel(
        vault: longVault(name),
        anchor: const Rect.fromLTWH(100, 100, 40, 40),
        groupId: Object(),
        onClose: () {},
      ),
    );
    expect(find.text(name), findsNothing);
    expect(find.byKey(const Key('vault-info-close')), findsNothing);
    expect(find.text('文件名'), findsOneWidget);
    expect(find.text('fixture.kdbx'), findsOneWidget);
    final label = t.getRect(find.text('所在文件夹'));
    final value = t.getRect(find.text('/synthetic'));
    expect(value.left, label.left);
    expect(value.top, greaterThanOrEqualTo(label.bottom));
  });

  testWidgets('库名与文件名相同时，桌面浮层隐藏重复的文件名', (t) async {
    const same = VaultSummary(
      sourceKind: VaultSourceKindView.local,
      id: 'same',
      fileName: 'same.kdbx',
      directory: '/synthetic',
      readOnly: false,
      canRevealInFileManager: false,
    );
    await _mount(
      t,
      VaultInfoPanel(
        vault: same,
        anchor: const Rect.fromLTWH(100, 100, 40, 40),
        groupId: Object(),
        onClose: () {},
      ),
    );
    expect(find.text('文件名'), findsNothing);
    expect(find.text('same.kdbx'), findsNothing);
    expect(find.text('所在文件夹'), findsOneWidget);
  });

  testWidgets('窄屏库信息的长库名可换行显示', (t) async {
    final name = List.filled(12, '合成示例').join();
    await _mount(
      t,
      VaultInfoPanel(
        vault: longVault(name),
        anchor: Rect.zero,
        groupId: Object(),
        onClose: () {},
      ),
      size: const Size(390, 844),
    );
    final title = t.getRect(find.text(name));
    expect(find.byKey(const Key('vault-info-close')), findsOneWidget);
    expect(title.height, greaterThan(40));
    expect(title.right, lessThan(390));
  });
}
