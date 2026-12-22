import 'package:flutter/foundation.dart'
    show debugDefaultTargetPlatformOverride;
import 'package:flutter/gestures.dart'
    show PointerDeviceKind, kPrimaryMouseButton;
import 'package:flutter/services.dart'
    show EventChannel, MethodCall, MethodChannel, MissingPluginException;
import 'package:flutter_test/flutter_test.dart';
import 'package:keeva/host/effect_host.dart';
import 'package:keeva/host/window_presentation.dart';
import 'package:keeva/platform/platform_channel.dart';
import 'package:keeva/src/rust/frb_generated.dart';
import 'package:keeva/theme/theme.dart';
import 'package:keeva/ui/ui.dart';
import 'package:material_ui/material_ui.dart';

import 'support/access_fixture.dart';

void main() {
  const macInsets = WindowInsets(
    topInset: 38,
    extendsIntoTitlebar: true,
    controlRects: [
      Rect.fromLTWH(14, 12, 14, 14),
      Rect.fromLTWH(34, 12, 14, 14),
      Rect.fromLTWH(54, 12, 14, 14),
    ],
  );

  void mockMethodChannel(
    WidgetTester t, {
    required Future<Object?>? Function(MethodCall call) onCall,
  }) {
    const channel = MethodChannel('keeva/platform');
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, onCall);
    addTearDown(
      () => t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        channel,
        null,
      ),
    );
  }

  group('PlatformChannel 窗口外框与事件协议', () {
    testWidgets('probeWindowInsets 解码顶栏信息，区分空响应和缺失端口', (t) async {
      const channel = PlatformChannel();
      mockMethodChannel(
        t,
        onCall: (call) async => switch (call.method) {
          'windowInsets' => {
            'topInset': 38.0,
            'extendsIntoTitlebar': true,
            'controlRects': [
              {'x': 14.0, 'y': 12.0, 'width': 14.0, 'height': 14.0},
              {'x': 34.0, 'y': 12.0, 'width': 14.0, 'height': 14.0},
            ],
          },
          _ => null,
        },
      );

      final parsed = (await channel.probeWindowInsets())!;
      expect(parsed.topInset, 38.0);
      expect(parsed.extendsIntoTitlebar, isTrue);
      expect(parsed.controlRects, const [
        Rect.fromLTWH(14, 12, 14, 14),
        Rect.fromLTWH(34, 12, 14, 14),
      ]);

      mockMethodChannel(t, onCall: (_) async => null);
      expect(await channel.probeWindowInsets(), WindowInsets.zero);

      mockMethodChannel(t, onCall: (_) async => throw MissingPluginException());
      expect(await channel.probeWindowInsets(), isNull);
    });

    testWidgets('windowInsetsChanges 实时转发全屏、缩放与控制区变化', (t) async {
      MockStreamHandlerEventSink? eventSink;
      t.binding.defaultBinaryMessenger.setMockStreamHandler(
        const EventChannel('keeva/platform/events'),
        MockStreamHandler.inline(
          onListen: (_, sink) {
            eventSink = sink;
          },
          onCancel: (_) {
            eventSink = null;
          },
        ),
      );
      addTearDown(
        () => t.binding.defaultBinaryMessenger.setMockStreamHandler(
          const EventChannel('keeva/platform/events'),
          null,
        ),
      );

      const channel = PlatformChannel();
      final received = <WindowInsets>[];
      final sub = channel.windowInsetsChanges().listen(received.add);
      addTearDown(sub.cancel);

      eventSink?.success({
        'event': 'windowInsetsChanged',
        'insets': {
          'topInset': 0.0,
          'extendsIntoTitlebar': false,
          'controlRects': [],
        },
      });
      eventSink?.success({
        'event': 'windowInsetsChanged',
        'insets': {
          'topInset': 44.0,
          'extendsIntoTitlebar': true,
          'controlRects': [
            {'x': 20.0, 'y': 16.0, 'width': 14.0, 'height': 14.0},
          ],
        },
      });
      await t.pump();

      expect(received, const [
        WindowInsets.zero,
        WindowInsets(
          topInset: 44,
          extendsIntoTitlebar: true,
          controlRects: [Rect.fromLTWH(20, 16, 14, 14)],
        ),
      ]);
    });

    testWidgets('startWindowDrag 与 performTitlebarDoubleClick 调用对应方法', (
      t,
    ) async {
      final calls = <String>[];
      mockMethodChannel(
        t,
        onCall: (call) async {
          calls.add(call.method);
          return null;
        },
      );
      const channel = PlatformChannel();
      await channel.startWindowDrag();
      await channel.performTitlebarDoubleClick();
      expect(calls, ['startWindowDrag', 'performTitlebarDoubleClick']);
    });
  });

  group('KWindowChrome 安全区与方向适配', () {
    Widget wrapApp({
      required WindowInsets insets,
      required Widget child,
      TextDirection direction = TextDirection.ltr,
      Size size = const Size(900, 640),
      FakeViewPadding padding = FakeViewPadding.zero,
      VoidCallback? onDrag,
      VoidCallback? onDoubleClick,
    }) => MaterialApp(
      debugShowCheckedModeBanner: false,
      theme: keevaTheme(brightness: Brightness.light),
      builder: (context, appChild) => Directionality(
        textDirection: direction,
        child: KWindowChrome.host(
          insets: insets,
          onStartWindowDrag: onDrag,
          onTitlebarDoubleClick: onDoubleClick,
          child: appChild!,
        ),
      ),
      home: child,
    );

    testWidgets('按系统上报 WindowInsets 避让并支持动态切换全屏归零与 LTR/RTL 镜像', (t) async {
      t.view
        ..devicePixelRatio = 1
        ..physicalSize = const Size(900, 640)
        ..padding = const FakeViewPadding(left: 12, right: 4);
      addTearDown(t.view.reset);

      late EdgeInsetsDirectional padding;
      Widget buildProbe(WindowInsets insets, TextDirection dir) => wrapApp(
        insets: insets,
        direction: dir,
        child: Builder(
          builder: (context) {
            padding = KWindowChrome.directionalPaddingOf(context);
            return const SizedBox.expand();
          },
        ),
      );

      await t.pumpWidget(buildProbe(macInsets, TextDirection.ltr));
      expect(padding, const EdgeInsetsDirectional.fromSTEB(12, 38, 4, 0));

      await t.pumpWidget(buildProbe(macInsets, TextDirection.rtl));
      expect(padding, const EdgeInsetsDirectional.fromSTEB(4, 38, 12, 0));

      await t.pumpWidget(buildProbe(WindowInsets.zero, TextDirection.ltr));
      expect(padding, const EdgeInsetsDirectional.fromSTEB(12, 0, 4, 0));
    });

    testWidgets('Windows/Linux 回退保持零顶栏边距，iOS/Android 使用系统安全区', (t) async {
      t.view
        ..devicePixelRatio = 1
        ..physicalSize = const Size(390, 844)
        ..padding = const FakeViewPadding(
          left: 12,
          top: 47,
          right: 12,
          bottom: 34,
        );
      addTearDown(t.view.reset);

      late EdgeInsets mobilePadding;
      await t.pumpWidget(
        wrapApp(
          insets: WindowInsets.zero,
          child: Builder(
            builder: (context) {
              mobilePadding = KWindowChrome.paddingOf(context);
              return const SizedBox.expand();
            },
          ),
        ),
      );
      expect(mobilePadding, const EdgeInsets.fromLTRB(12, 47, 12, 34));

      t.view.padding = FakeViewPadding.zero;
      late EdgeInsets desktopFallback;
      await t.pumpWidget(
        wrapApp(
          insets: WindowInsets.zero,
          child: Builder(
            builder: (context) {
              desktopFallback = KWindowChrome.paddingOf(context);
              return const SizedBox.expand();
            },
          ),
        ),
      );
      expect(desktopFallback, EdgeInsets.zero);
    });
  });

  group('桌面顶栏仅空白区拖动与双击隔离', () {
    testWidgets('仅左键鼠标在顶栏空白区拖动或双击触发宿主端口，控件/输入框/系统按钮/内容区不触发', (t) async {
      t.view
        ..devicePixelRatio = 1
        ..physicalSize = const Size(900, 640)
        ..padding = FakeViewPadding.zero;
      addTearDown(t.view.reset);

      var drags = 0;
      var doubleClicks = 0;
      final controller = TextEditingController(text: 'demo');
      addTearDown(controller.dispose);

      Future<void> mouseDrag(Offset from, Offset to) async {
        final g = await t.createGesture(
          kind: PointerDeviceKind.mouse,
          buttons: kPrimaryMouseButton,
        );
        await g.down(from);
        await g.moveTo(to);
        await g.up();
        await t.pump();
      }

      Future<void> mouseDoubleClick(Offset at) async {
        final g = await t.createGesture(
          kind: PointerDeviceKind.mouse,
          buttons: kPrimaryMouseButton,
        );
        await g.down(at);
        await g.up();
        await t.pump(const Duration(milliseconds: 40));
        await g.down(at);
        await g.up();
        await t.pump();
      }

      var showScrim = false;
      late StateSetter updateHarness;
      await t.pumpWidget(
        MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: keevaTheme(brightness: Brightness.light),
          builder: (context, child) => KWindowChrome.host(
            insets: macInsets,
            onStartWindowDrag: () => drags++,
            onTitlebarDoubleClick: () => doubleClicks++,
            child: child!,
          ),
          home: Material(
            type: MaterialType.transparency,
            child: StatefulBuilder(
              builder: (context, setState) {
                updateHarness = setState;
                return KAmbientCanvas(
                  child: Stack(
                    children: [
                      KWindowChrome.titlebarDragBand(context),
                      Positioned(
                        left: 120,
                        top: 4,
                        child: KButton('按钮', onPressed: () {}),
                      ),
                      Positioned(
                        left: 260,
                        top: 4,
                        width: 180,
                        child: KInputSurface(controller: controller),
                      ),
                      Positioned(
                        left: 480,
                        top: 4,
                        width: 80,
                        height: 30,
                        child: GestureDetector(
                          behavior: HitTestBehavior.opaque,
                          onTap: () {},
                          child: const SizedBox.expand(),
                        ),
                      ),
                      if (showScrim) const KModalScrim(dismissible: false),
                    ],
                  ),
                );
              },
            ),
          ),
        ),
      );

      // 1. Blank area inside titlebar [0, 38) -> drag works and double-click works.
      await mouseDrag(const Offset(700, 18), const Offset(720, 22));
      expect(drags, 1);
      expect(doubleClicks, 0);

      await mouseDoubleClick(const Offset(700, 18));
      expect(doubleClicks, 1);
      expect(drags, 1);

      // 2. Traffic light controlRects -> ignored.
      await mouseDrag(const Offset(20, 18), const Offset(40, 20));
      await mouseDoubleClick(const Offset(20, 18));
      expect(drags, 1);
      expect(doubleClicks, 1);

      // 3. KButton inside titlebar band -> ignored.
      final buttonCenter = t.getCenter(find.text('按钮'));
      await mouseDrag(buttonCenter, buttonCenter + const Offset(18, 0));
      await mouseDoubleClick(buttonCenter);
      expect(drags, 1);
      expect(doubleClicks, 1);

      // 4. KInputSurface inside titlebar band -> ignored.
      final fieldCenter = t.getCenter(find.byType(KInputSurface));
      await mouseDrag(fieldCenter, fieldCenter + const Offset(20, 0));
      await mouseDoubleClick(fieldCenter);
      expect(drags, 1);
      expect(doubleClicks, 1);

      // 5. Generic GestureDetector inside titlebar band -> ignored.
      await mouseDrag(const Offset(520, 18), const Offset(540, 18));
      await mouseDoubleClick(const Offset(520, 18));
      expect(drags, 1);
      expect(doubleClicks, 1);

      // 6. Blank content below topInset (y >= 38) -> ignored.
      await mouseDrag(const Offset(700, 120), const Offset(730, 140));
      await mouseDoubleClick(const Offset(700, 120));
      expect(drags, 1);
      expect(doubleClicks, 1);

      // 7. Touch pointer inside blank titlebar -> ignored.
      await t.dragFrom(const Offset(700, 18), const Offset(30, 0));
      expect(drags, 1);

      // 8. Top modal scrim naturally blocks underlying drag band -> ignored.
      updateHarness(() => showScrim = true);
      await t.pump();
      await mouseDrag(const Offset(700, 18), const Offset(730, 22));
      await mouseDoubleClick(const Offset(700, 18));
      expect(drags, 1);
      expect(doubleClicks, 1);
    });

    testWidgets('未声明 KWindowDragArea 时顶栏空白处拖动和双击均不触发', (t) async {
      t.view
        ..devicePixelRatio = 1
        ..physicalSize = const Size(900, 640)
        ..padding = FakeViewPadding.zero;
      addTearDown(t.view.reset);

      var drags = 0;
      var doubleClicks = 0;
      await t.pumpWidget(
        MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: keevaTheme(brightness: Brightness.light),
          builder: (context, child) => KWindowChrome.host(
            insets: macInsets,
            onStartWindowDrag: () => drags++,
            onTitlebarDoubleClick: () => doubleClicks++,
            child: child!,
          ),
          home: const KAmbientCanvas(child: SizedBox.expand()),
        ),
      );

      final g = await t.createGesture(
        kind: PointerDeviceKind.mouse,
        buttons: kPrimaryMouseButton,
      );
      await g.down(const Offset(700, 18));
      await g.moveTo(const Offset(730, 22));
      await g.up();
      await t.pump();

      await g.down(const Offset(700, 18));
      await g.up();
      await t.pump(const Duration(milliseconds: 40));
      await g.down(const Offset(700, 18));
      await g.up();
      await t.pump();

      expect(drags, 0);
      expect(doubleClicks, 0);
    });

    testWidgets('Windows 右侧标题栏按钮区域排除拖动与双击，左侧空白区域正常响应', (t) async {
      t.view
        ..devicePixelRatio = 1
        ..physicalSize = const Size(900, 640)
        ..padding = FakeViewPadding.zero;
      addTearDown(t.view.reset);

      const winInsets = WindowInsets(
        topInset: 40,
        extendsIntoTitlebar: true,
        controlRects: [
          Rect.fromLTWH(762, 0, 46, 36),
          Rect.fromLTWH(808, 0, 46, 36),
          Rect.fromLTWH(854, 0, 46, 36),
        ],
      );
      var drags = 0;
      var doubleClicks = 0;
      final controls = <String>[];

      await t.pumpWidget(
        MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: keevaTheme(
            brightness: Brightness.light,
            platform: TargetPlatform.windows,
          ),
          builder: (context, child) => KWindowChrome.host(
            insets: winInsets,
            onStartWindowDrag: () => drags++,
            onTitlebarDoubleClick: () => doubleClicks++,
            onWindowControl: (action) async {
              controls.add(action);
            },
            child: child!,
          ),
          home: const KAmbientCanvas(
            child: Align(
              alignment: Alignment.topCenter,
              child: KWindowDragArea(child: SizedBox(width: 900, height: 40)),
            ),
          ),
        ),
      );

      final g = await t.createGesture(
        kind: PointerDeviceKind.mouse,
        buttons: kPrimaryMouseButton,
      );
      // Left blank titlebar area drags and double-clicks normally.
      await g.down(const Offset(300, 18));
      await g.moveTo(const Offset(330, 22));
      await g.up();
      await t.pump();
      expect(drags, 1);

      await g.down(const Offset(300, 18));
      await g.up();
      await t.pump(const Duration(milliseconds: 40));
      await g.down(const Offset(300, 18));
      await g.up();
      await t.pump();
      expect(doubleClicks, 1);

      // Right-side Windows caption button rect must not trigger drag or double-click.
      await g.down(const Offset(875, 18));
      await g.moveTo(const Offset(885, 22));
      await g.up();
      await t.pump();
      expect(drags, 1);
      expect(doubleClicks, 1);

      await t.tapAt(const Offset(785, 18));
      await t.pump();
      expect(controls, ['close', 'minimize']);
    });

    testWidgets('Linux 通过 buildAppWindowChrome 渲染沉浸标题栏按钮', (t) async {
      RustLib.initMock(api: AccessFixture());
      debugDefaultTargetPlatformOverride = TargetPlatform.linux;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      t.view
        ..devicePixelRatio = 1
        ..physicalSize = const Size(900, 640)
        ..padding = FakeViewPadding.zero;
      addTearDown(t.view.reset);

      final messenger = t.binding.defaultBinaryMessenger;
      final actions = <String>[];
      const platformChannel = MethodChannel('keeva/platform');
      messenger.setMockMethodCallHandler(platformChannel, (call) async {
        if (call.method == 'performWindowControl') {
          final args = call.arguments as Map<Object?, Object?>;
          actions.add(args['action'] as String);
        }
        return null;
      });
      addTearDown(
        () => messenger.setMockMethodCallHandler(platformChannel, null),
      );

      final host = EffectHost(
        const PlatformChannel(),
        observeSystemEvents: false,
      );
      addTearDown(host.dispose);

      const linuxInsets = WindowInsets(
        topInset: 38,
        extendsIntoTitlebar: true,
        controlRects: [Rect.fromLTWH(782, 0, 118, 38)],
      );

      await t.pumpWidget(
        MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: keevaTheme(
            brightness: Brightness.dark,
            platform: TargetPlatform.linux,
          ),
          builder: (_, child) => buildAppWindowChrome(
            host: host,
            platform: const PlatformChannel(),
            insets: linuxInsets,
            child: child!,
          ),
          home: const SizedBox.expand(),
        ),
      );

      expect(find.byKey(const Key('window-control-minimize')), findsOneWidget);
      expect(find.byKey(const Key('window-control-maximize')), findsOneWidget);
      expect(find.byKey(const Key('window-control-close')), findsOneWidget);

      final clip = t.widget<ClipRSuperellipse>(find.byType(ClipRSuperellipse));
      expect(clip.borderRadius, BorderRadius.circular(KRadius.dialog));

      await t.tap(find.byKey(const Key('window-control-maximize')));
      await t.pump();
      expect(actions, ['maximize']);

      const maximizedInsets = WindowInsets(
        topInset: 38,
        extendsIntoTitlebar: true,
        isMaximized: true,
        controlRects: [Rect.fromLTWH(782, 0, 118, 38)],
      );
      await t.pumpWidget(
        MaterialApp(
          debugShowCheckedModeBanner: false,
          theme: keevaTheme(
            brightness: Brightness.dark,
            platform: TargetPlatform.linux,
          ),
          builder: (_, child) => buildAppWindowChrome(
            host: host,
            platform: const PlatformChannel(),
            insets: maximizedInsets,
            child: child!,
          ),
          home: const SizedBox.expand(),
        ),
      );
      expect(find.byType(ClipRSuperellipse), findsNothing);
    });
  });
}
