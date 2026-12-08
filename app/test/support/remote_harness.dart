import 'package:flutter_test/flutter_test.dart';
import 'package:keelune/host/effect_host.dart';
import 'package:keelune/pages/app_shell.dart';
import 'package:keelune/platform/platform_channel.dart';
import 'package:keelune/src/rust/api/access.dart';
import 'package:keelune/theme/theme.dart';
import 'package:keelune/ui/ui.dart';
import 'package:material_ui/material_ui.dart';

import 'remote_fixture.dart';

class RemoteTestPlatform extends PlatformChannel {
  const RemoteTestPlatform();
  @override
  Stream<String> systemEvents() => const Stream.empty();
  @override
  Stream<void> stateChanges() => const Stream.empty();
  @override
  Stream<DroppedFile> fileDrops() => const Stream.empty();
  @override
  Stream<LocalIpcEvent> localIpcEvents() => const Stream.empty();
}

Future<({EffectHost host, GlobalKey boundary})> mountRemoteShell(
  WidgetTester tester,
  RemoteFixture api, {
  Size size = const Size(1036, 690),
  ThemeData? theme,
  double textScale = 1,
  bool unlocked = false,
}) async {
  tester.view
    ..devicePixelRatio = 1
    ..physicalSize = size;
  addTearDown(tester.view.reset);
  api.startup = api.recent.firstOrNull?.id;
  if (unlocked) api.phase = AccessPhase.unlocked;
  const platform = RemoteTestPlatform();
  final host = EffectHost(platform, clock: () => BigInt.from(424242));
  addTearDown(host.dispose);
  final boundary = GlobalKey();
  await tester.pumpWidget(
    RepaintBoundary(
      key: boundary,
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: (theme ?? keeluneTheme(brightness: Brightness.light)).copyWith(
          platform: size.width < KBreakpoint.medium
              ? TargetPlatform.iOS
              : TargetPlatform.macOS,
        ),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(context)
              .copyWith(textScaler: TextScaler.linear(textScale)),
          child: KFocusVisibility(child: child!),
        ),
        home: AppShell(host: host, platform: platform),
      ),
    ),
  );
  await tester.pumpAndSettle();
  return (host: host, boundary: boundary);
}

Finder remoteKey(String key) => find.byKey(Key(key));
Future<void> tapRemote(WidgetTester tester, String key) async {
  final target = remoteKey(key);
  await tester.ensureVisible(target);
  await tester.tap(target);
  await tester.pumpAndSettle();
}

EditableText remoteInput(WidgetTester tester, String key) =>
    tester.widget<EditableText>(
      find.descendant(of: remoteKey(key), matching: find.byType(EditableText)),
    );

bool remoteButtonFocused(WidgetTester tester, String key) =>
    tester
        .widget<FocusableActionDetector>(
          find.descendant(
            of: remoteKey(key),
            matching: find.byType(FocusableActionDetector),
          ),
        )
        .focusNode
        ?.hasFocus ??
    false;
