import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:keeva/platform/platform_channel.dart';

import 'support/actions.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('Windows 真实宿主通道：应用支持目录、剪贴板令牌、窗口内边距、FRB 动态库与 unsupported 边界', (
    t,
  ) async {
    await initTestRustLib();
    const channel = PlatformChannel();

    final supportDir = await channel.applicationSupportDirectory();
    expect(supportDir, isNotEmpty);
    expect(supportDir.toLowerCase(), contains('keeva'));

    final capability = await channel.biometricCapability();
    expect(BiometricCapability.values.contains(capability), isTrue);

    final insets = await channel.probeWindowInsets();
    expect(insets, isNotNull);
    expect(insets!.topInset, greaterThanOrEqualTo(0));

    final token = await channel.clipboardWrite(
      'synthetic-win-it-secret',
      concealed: true,
    );
    expect(token, isNotEmpty);
    final wrongSequenceToken = '${int.parse(token) + 1}';
    expect(
      await channel.clipboardClearIfToken('wrong-token'),
      ClipboardClearResult.failed,
    );
    expect(
      await channel.clipboardClearIfToken(wrongSequenceToken),
      ClipboardClearResult.ownerChanged,
    );
    expect(
      await channel.clipboardClearIfToken(token),
      ClipboardClearResult.cleared,
    );
    expect(
      await channel.clipboardClearIfToken(token),
      ClipboardClearResult.ownerChanged,
    );

    for (final call in <Future<Object?> Function()>[
      () => channel.setMenuItems(const {}),
      () => channel.setSecureInputActive(true),
      () => channel.pickPhotoImage(maxEdgePx: 1024, maxBytes: 1024 * 1024),
      () => channel.captureCameraImage(maxEdgePx: 1024, maxBytes: 1024 * 1024),
    ]) {
      await expectLater(
        call(),
        throwsA(
          isA<PlatformException>().having((e) => e.code, 'code', 'unsupported'),
        ),
      );
    }
  }, skip: !Platform.isWindows);
}
