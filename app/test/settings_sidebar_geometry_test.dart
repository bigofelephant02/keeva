import 'package:flutter_test/flutter_test.dart';
import 'package:keelune/src/rust/frb_generated.dart';
import 'package:material_ui/material_ui.dart';

import 'support/library_settings_harness.dart';
import 'support/structure_fixture.dart';

void main() {
  final api = WorkspaceStructureFixture();
  RustLib.initMock(api: api);
  setUp(api.resetStructure);

  testWidgets('双栏设置分类保留文字上下留白和分组间距', (tester) async {
    await mountLibrarySettings(tester, api);
    Rect category(String id) =>
        tester.getRect(settingsKey('settings-category-$id'));
    final first = category('appearance');
    final next = category('security');
    final firstLabel = tester.getRect(find.text('外观'));
    final appHeading = tester.getRect(find.text('应用'));
    final vaultHeading = tester.getRect(find.textContaining('当前密码库 ·'));
    final lastApp = category('diagnostics');
    final firstVault = category('general');

    expect(first.height, greaterThanOrEqualTo(firstLabel.height * 2));
    expect(next.height, first.height);
    expect(firstVault.height, first.height);
    expect(appHeading.left, vaultHeading.left);
    expect(appHeading.left, greaterThan(first.left));
    expect(firstLabel.left, greaterThan(appHeading.left));
    final rowGap = next.top - first.bottom;
    final headingGap = first.top - appHeading.bottom;
    expect(headingGap, greaterThan(rowGap));
    expect(firstVault.top - vaultHeading.bottom, headingGap);
    expect(vaultHeading.top - lastApp.bottom, greaterThan(headingGap));
    expect(category('autofill').bottom, lessThan(lastApp.top));
  }, variant: TargetPlatformVariant.only(TargetPlatform.macOS));
}
