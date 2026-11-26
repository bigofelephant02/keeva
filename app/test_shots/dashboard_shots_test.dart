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
    int entry = 1,
    bool editing = false,
  }) async {
    await tester.runAsync(_loadFonts);
    tester.view.physicalSize = const Size(2640, 1640);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.reset);
    for (final (variant, b, hc) in const [
      ('light', Brightness.light, false),
      ('dark', Brightness.dark, false),
      ('hc-light', Brightness.light, true),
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
              fontFamily: 'ShotLatin',
              fontFamilyFallback: const ['ShotHan'],
            ),
            home: DashboardPage(
              vault: kSyntheticVault,
              access: access,
              initialEntry: entry,
              initialEditing: editing,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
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
}
