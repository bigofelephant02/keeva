import 'package:flutter_test/flutter_test.dart';
import 'package:keeva/src/rust/frb_generated.dart';
import 'package:material_ui/material_ui.dart';

import 'support/structure_fixture.dart';
import 'support/workspace_harness.dart';

void main() {
  final api = WorkspaceStructureFixture();
  RustLib.initMock(api: api);

  testWidgets('折叠导航的浏览、工具和分组各使用对应的行间距', (tester) async {
    api.resetStructure();
    await mountWorkspace(tester, api, size: const Size(900, 800));

    Rect row(String key) => tester.getRect(workspaceKey(key));
    final all = row('group-all');
    final favorite = row('workspace-favorites');
    final totp = row('workspace-totp');
    final tags = row('workspace-tags');
    final generator = row('workspace-generator');
    final create = row('workspace-new-group');
    final work = row('group-work');
    final home = row('group-home');
    final last = row('group-finance');
    final recycle = row('workspace-recycle');

    final browsingGap = favorite.top - all.bottom;
    final toolGap = generator.top - tags.bottom;
    final headerGap = create.top - generator.bottom;
    final recycleGap = recycle.top - last.bottom;
    expect(totp.top - favorite.bottom, browsingGap);
    expect(tags.top - totp.bottom, browsingGap);
    expect(toolGap, greaterThan(browsingGap));
    expect(headerGap, greaterThan(toolGap));
    expect(headerGap, lessThan(recycleGap));
    expect(work.top - create.bottom, browsingGap);
    expect(home.top, work.bottom);
    expect(work.height, all.height);
  });

  testWidgets('触控折叠导航保留分组间隔和分隔线留白', (tester) async {
    api.resetStructure();
    await mountWorkspace(
      tester,
      api,
      size: const Size(900, 800),
      inputPlatform: TargetPlatform.iOS,
    );
    Rect row(String key) => tester.getRect(workspaceKey(key));
    final browsingGap =
        row('workspace-favorites').top - row('group-all').bottom;
    final groupGap = row('group-home').top - row('group-work').bottom;
    final toolsGap =
        row('workspace-generator').top - row('workspace-tags').bottom;
    final recycleGap =
        row('workspace-recycle').top - row('group-finance').bottom;
    expect(groupGap, browsingGap);
    expect(toolsGap, recycleGap);
  });
}
