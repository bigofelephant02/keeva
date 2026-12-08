import 'package:keelune/src/rust/api/remote.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keelune/pages/unlock_page.dart';
import 'package:keelune/pages/vault_info_panel.dart';
import 'package:keelune/src/rust/api/access.dart';
import 'package:keelune/theme/theme.dart';
import 'package:material_ui/material_ui.dart';

Future<void> _mount(WidgetTester t, Widget child) async {
  t.view
    ..devicePixelRatio = 1
    ..physicalSize = const Size(900, 850);
  addTearDown(t.view.reset);
  await t.pumpWidget(
    MaterialApp(
      theme: keeluneTheme(brightness: Brightness.light)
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
      ),
      onIntent: (_) {},
      onCreate: () {},
    );
    Rect mark() => t.getRect(find.byType(Image));
    double titleGap() => t.getRect(find.text('Keelune')).top - mark().bottom;
    await _mount(t, page);
    final desktopMark = mark();
    final desktopGap = titleGap();
    final title = t.getRect(find.text('Keelune'));
    final open = t.getRect(find.byKey(const Key('open')));
    expect(open.top - title.bottom, closeTo(KSpace.welcomeActionGap, 1));
    t.view.physicalSize = const Size(390, 850);
    await t.pumpAndSettle();
    expect(mark().width, lessThan(desktopMark.width));
    expect(titleGap(), lessThan(desktopGap));
  });

  testWidgets('新建库提示更靠近提交按钮', (t) async {
    await _mount(
      t,
      CreateVaultForm(onCancel: () {}, onSubmit: (_, _, _, _) async {}),
    );
    Rect bounds(String key) => t.getRect(find.byKey(Key(key)));
    final notice = bounds('create-notice');
    final submit = bounds('create-submit');
    final noticeGap = submit.top - notice.bottom;
    final actionGap = bounds('create-cancel').top - submit.bottom;
    expect(noticeGap, lessThan(notice.height));
    expect(actionGap, lessThan(noticeGap));
  });

  testWidgets('长库名可换行并与关闭按钮分开', (t) async {
    final name = List.filled(12, '合成示例').join();
    await _mount(
      t,
      VaultInfoPanel(
        vault: VaultSummary(
          sourceKind: VaultSourceKindView.local,
          id: 'fixture',
          displayName: name,
          fileName: 'fixture.kdbx',
          directory: '/synthetic',
          readOnly: false,
        ),
        anchor: const Rect.fromLTWH(100, 100, 40, 40),
        groupId: Object(),
        onClose: () {},
      ),
    );
    final title = t.getRect(find.text(name));
    final close = t.getRect(find.byKey(const Key('vault-info-close')));
    expect(title.height, greaterThan(close.height));
    expect(title.right, lessThan(close.left));
  });
}
