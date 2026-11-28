// 评审截图（docs/dev/testing.md §2「评审截图」）：Dashboard 布局各状态。
// 对照 H5 dashboard-view 人工评审；不做像素断言，不进 make test。只用合成数据。

import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart' show FontLoader, rootBundle;
import 'package:flutter_test/flutter_test.dart';
import 'package:keelune/pages/dashboard/dashboard_page.dart';
import 'package:keelune/pages/dashboard/synthetic.dart';
import 'package:keelune/theme/theme.dart';
import 'package:material_ui/material_ui.dart';

const _shotsDir = String.fromEnvironment('SHOTS_DIR');
const _latin = String.fromEnvironment('FONT_LATIN');
const _han = String.fromEnvironment('FONT_HAN');

Future<void> _loadFile(String family, String path) async {
  final bytes = Uint8List.fromList(File(path).readAsBytesSync());
  await (FontLoader(
    family,
  )..addFont(Future.value(ByteData.view(bytes.buffer)))).load();
}

Future<void> _loadFonts() async {
  if (_latin.isEmpty || _han.isEmpty) {
    throw StateError('FONT_LATIN / FONT_HAN 未设置；请用 make shots 运行。');
  }
  await _loadFile('ShotLatin', _latin);
  await _loadFile('ShotHan', _han);
  await (FontLoader(
    'MaterialIcons',
  )..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'))).load();
}

void main() {
  setUpAll(() {
    if (_shotsDir.isEmpty) throw StateError('SHOTS_DIR 未设置；请用 make shots 运行。');
    Directory(_shotsDir).createSync(recursive: true);
  });

  Future<void> shot(
    WidgetTester tester,
    String name, {
    DashboardAccess access = DashboardAccess.write,
    int? entry = 1,
    bool editing = false,
    Size size = const Size(1320, 820),
    DashboardSection section = DashboardSection.all,
    Future<void> Function(WidgetTester)? act,
  }) async {
    await tester.runAsync(_loadFonts);
    tester.view.physicalSize = size * 2;
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    for (final (variant, b, hc, style) in const [
      ('light', Brightness.light, false, KColorStyle.standard),
      ('dark', Brightness.dark, false, KColorStyle.standard),
      ('hc-light', Brightness.light, true, KColorStyle.standard),
      ('vibrant-light', Brightness.light, false, KColorStyle.vibrant),
      ('vibrant-dark', Brightness.dark, false, KColorStyle.vibrant),
    ]) {
      final key = GlobalKey();
      await tester.pumpWidget(
        RepaintBoundary(
          key: key,
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: keeluneTheme(
              brightness: b,
              highContrast: hc,
              style: style,
              fontFamily: 'ShotLatin',
              fontFamilyFallback: const ['ShotHan'],
            ),
            home: DashboardPage(
              vault: kSyntheticVault,
              access: access,
              initialEntry: entry,
              initialEditing: editing,
              initialSection: section,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      if (act != null) await act(tester);
      await tester.runAsync(() async {
        final boundary =
            key.currentContext!.findRenderObject()! as RenderRepaintBoundary;
        final image = await boundary.toImage(pixelRatio: 2);
        final png = await image.toByteData(format: ui.ImageByteFormat.png);
        File('$_shotsDir/dashboard-$name-$variant.png')
            .writeAsBytesSync(png!.buffer.asUint8List());
      });
    }
  }

  testWidgets('list-detail', (t) => shot(t, 'list-detail', entry: 2));
  testWidgets('edit', (t) => shot(t, 'edit', entry: 2, editing: true));
  testWidgets(
    'read-only',
    (t) => shot(t, 'read-only', access: DashboardAccess.read, entry: 2),
  );
  testWidgets(
    'rail',
    (t) => shot(
      t,
      'rail',
      entry: 2,
      act: (t) async {
        await t.tap(find.byKey(const Key('toggle-sidebar')));
        await t.pumpAndSettle();
      },
    ),
  );
  testWidgets(
    'medium',
    (t) => shot(t, 'medium', entry: 2, size: const Size(900, 760)),
  );
  testWidgets(
    'narrow-list',
    (t) => shot(t, 'narrow-list', entry: 2, size: const Size(420, 760)),
  );
  testWidgets(
    'narrow-detail',
    (t) => shot(
      t,
      'narrow-detail',
      entry: 2,
      size: const Size(420, 760),
      act: (t) async {
        await t.tap(find.byKey(const Key('entry-row-2')));
        await t.pumpAndSettle();
      },
    ),
  );
  testWidgets(
    'recycle',
    (t) => shot(t, 'recycle', entry: 10, section: DashboardSection.recycle),
  );
  testWidgets(
    'favorite',
    (t) => shot(
      t,
      'favorite',
      entry: 1,
      act: (t) async {
        await t.tap(find.byKey(const Key('nav-favorite')));
        await t.pumpAndSettle();
      },
    ),
  );
  testWidgets(
    'tag-filter',
    (t) => shot(
      t,
      'tag-filter',
      entry: 2,
      act: (t) async {
        await t.tap(find.byKey(const Key('nav-tags')));
        await t.pumpAndSettle();
        await t.tap(find.byKey(const Key('filter-tag-工作')));
        await t.pumpAndSettle();
        await t.tap(find.byKey(const Key('nav-tags')));
        await t.pumpAndSettle();
      },
    ),
  );
  testWidgets(
    'field-popover',
    (t) => shot(
      t,
      'field-popover',
      entry: 2,
      editing: true,
      act: (t) async {
        await t.tap(find.byKey(const Key('add-field')));
        await t.pumpAndSettle();
      },
    ),
  );
  testWidgets(
    'tag-dialog',
    (t) => shot(
      t,
      'tag-dialog',
      entry: 2,
      editing: true,
      act: (t) async {
        await t.tap(find.byKey(const Key('editor-tags')));
        await t.pumpAndSettle();
      },
    ),
  );
}
