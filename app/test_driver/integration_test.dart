import 'dart:io';

import 'package:integration_test/integration_test_driver_extended.dart';

Future<void> main() async {
  final outDir =
      Platform.environment['INTEGRATION_SHOTS_DIR'] ??
      '../target/integration-shots';
  final dir = Directory(outDir);
  if (!dir.existsSync()) dir.createSync(recursive: true);

  await integrationDriver(
    onScreenshot: (String name, List<int> bytes, [Map<String, Object?>? _]) async {
      final file = File('${dir.path}/$name.png');
      file.writeAsBytesSync(bytes, flush: true);
      return true;
    },
  );
}
