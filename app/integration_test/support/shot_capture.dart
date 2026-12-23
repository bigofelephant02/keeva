import 'dart:io' show Directory, File, Platform;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/rendering.dart' show RenderRepaintBoundary;
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:material_ui/material_ui.dart';

const captureShotsEnabled = bool.fromEnvironment('CAPTURE_SHOTS');
const _directShotsDir = String.fromEnvironment('INTEGRATION_SHOTS_DIR');

/// Shared screenshot helper for live macOS and Android integration runs.
///
/// On macOS, `plugins.flutter.io/integration_test` does not implement
/// `captureScreenshot`, so we rasterize the live `RepaintBoundary` wrapping
/// the root app (including root `Overlay`, dialogs, and toasts) directly to
/// `INTEGRATION_SHOTS_DIR`. On Android we use `takeScreenshot` through
/// `flutter drive` (with `convertFlutterSurfaceToImage`), and if
/// `INTEGRATION_SHOTS_DIR` is provided on Android we write directly there too.
class IntegrationShotCapture {
  IntegrationShotCapture(this.binding);

  final IntegrationTestWidgetsFlutterBinding binding;
  final GlobalKey boundaryKey = GlobalKey();
  bool _androidConverted = false;

  Widget wrap(Widget child) => RepaintBoundary(key: boundaryKey, child: child);

  Future<void> pumpFrames(WidgetTester t, [int count = 8]) async {
    for (var i = 0; i < count; i++) {
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 45)),
      );
      await t.pump();
    }
  }

  Future<void> capture(WidgetTester t, String name) async {
    if (!captureShotsEnabled) return;
    await pumpFrames(t, 10);
    final useDirect = _directShotsDir.isNotEmpty && !kIsWeb;
    if (useDirect) {
      await t.runAsync(() async {
        final ctx = boundaryKey.currentContext;
        if (ctx == null) {
          throw StateError('Missing RepaintBoundary context for shot $name');
        }
        final boundary = ctx.findRenderObject()! as RenderRepaintBoundary;
        final ratio = t.view.devicePixelRatio;
        final image = await boundary.toImage(pixelRatio: ratio);
        try {
          final data = await image.toByteData(format: ui.ImageByteFormat.png);
          final dir = Directory(_directShotsDir);
          if (!dir.existsSync()) dir.createSync(recursive: true);
          await File('${dir.path}/$name.png')
              .writeAsBytes(data!.buffer.asUint8List(), flush: true);
        } finally {
          image.dispose();
        }
      });
      return;
    }

    if (!kIsWeb && Platform.isAndroid && !_androidConverted) {
      await binding.convertFlutterSurfaceToImage();
      _androidConverted = true;
      await pumpFrames(t, 4);
    }
    await binding.takeScreenshot(name);
  }
}
