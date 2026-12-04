import 'package:flutter/gestures.dart'
    show PointerDeviceKind, kPrimaryMouseButton;
import 'package:flutter/services.dart'
    show EventChannel, MethodCall, MethodChannel;
import 'package:flutter_test/flutter_test.dart';
import 'package:keelune/platform/platform_channel.dart';
import 'package:keelune/theme/theme.dart';
import 'package:keelune/ui/ui.dart';
import 'package:material_ui/material_ui.dart';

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
    const channel = MethodChannel('keelune/platform');
    t.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, onCall);
    addTearDown(
      () => t.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        channel,
        null,
      ),
    );
  }

  group('PlatformChannel 窗口外框与事件协议', () {
    testWidgets('windowInsets 解码顶栏边距与控件矩形，未返回时回退为零边距', (t) async {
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

      final parsed = await channel.windowInsets();
      expect(parsed.topInset, 38.0);
      expect(parsed.extendsIntoTitlebar, isTrue);
      expect(parsed.controlRects, const [
        Rect.fromLTWH(14, 12, 14, 14),
        Rect.fromLTWH(34, 12, 14, 14),
      ]);

      mockMethodChannel(t, onCall: (_) async => null);
      final fallback = await channel.windowInsets();
      expect(fallback, WindowInsets.zero);
      expect(fallback.extendsIntoTitlebar, isFalse);
      expect(fallback.topInset, 0);
    });

    testWidgets('windowInsetsChanges 实时转发全屏、缩放与控制区变化', (t) async {
      MockStreamHandlerEventSink? eventSink;
      t.binding.defaultBinaryMessenger.setMockStreamHandler(
        const EventChannel('keelune/platform/events'),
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
          const EventChannel('keelune/platform/events'),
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
      theme: keeluneTheme(brightness: Brightness.light),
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
        ..padding = FakeViewPadding.zero;
      addTearDown(t.view.reset);

      late EdgeInsets padding;
      late EdgeInsetsDirectional titlebarDir;

      Widget buildProbe(WindowInsets insets, TextDirection dir) => wrapApp(
        insets: insets,
        direction: dir,
        child: Builder(
          builder: (context) {
            padding = KWindowChrome.paddingOf(context);
            titlebarDir = KWindowChrome.directionalTitlebarPaddingOf(context);
            return const SizedBox.expand();
          },
        ),
      );

      // LTR macOS windowed
      await t.pumpWidget(buildProbe(macInsets, TextDirection.ltr));
      expect(padding.top, 38);
      expect(titlebarDir.start, 68);
      expect(titlebarDir.end, 0);

      // RTL with top-left system controls flips physical left to directional end
      await t.pumpWidget(buildProbe(macInsets, TextDirection.rtl));
      expect(padding.top, 38);
      expect(titlebarDir.start, 0);
      expect(titlebarDir.end, 68);

      // Fullscreen clears desktop titlebar inset
      await t.pumpWidget(buildProbe(WindowInsets.zero, TextDirection.ltr));
      expect(padding.top, 0);
      expect(titlebarDir, EdgeInsetsDirectional.zero);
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
          theme: keeluneTheme(brightness: Brightness.light),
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
          theme: keeluneTheme(brightness: Brightness.light),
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
  });
}
