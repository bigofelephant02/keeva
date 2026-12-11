import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' show SemanticsAction, Tristate;

import 'package:flutter/foundation.dart'
    show defaultTargetPlatform, debugDefaultTargetPlatformOverride;
import 'package:flutter/gestures.dart' show PointerDeviceKind;
import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:flutter_test/flutter_test.dart';
import 'package:keelune/pages/shared/entry_visuals.dart';
import 'package:keelune/src/rust/api/session_views.dart';
import 'package:keelune/src/rust/frb_generated.dart';
import 'package:keelune/theme/theme.dart';
import 'package:keelune/ui/ui.dart';
import 'package:material_ui/material_ui.dart';

import 'support/access_fixture.dart';
import 'support/workspace_fixture.dart';

class _IconSpyApi extends AccessFixture {
  final List<(String session, String id)> iconCalls = [];
  OpenErrorView? iconError;

  static final Uint8List _syntheticPng = base64Decode(
    'iVBORw0KGgoAAAANSUhEUgAAACAAAAAgCAIAAAD8GO2jAAAA1klEQVR4nO2VvQ0CMQxGHetWgRUokDwINR0SFWNcdUMwCIV3IBKzQIEOBeXXTsJdgbtL8Z7zObmYzf4IPQu70uEv+NkM7GjsaHoJ7IwOOmoF9hvqO1Z/TLeXZ+KzVEDTocTh0wHAZH8VNNNv5yvIa+kZkBNOOiiNQEesiog85XDaKQWx9slZf9PTDlSHMzjchENzikgyG6xvP70JzQ74/giuBx0obZ8j9JgDG9KDDkFEXED3Hdj23vqFDcMJbqIoIhbSXQdm22cV/ePIPziVtfSDA+sXvADFKEBGsHULIQAAAABJRU5ErkJggg==',
  );

  void resetSpy() {
    iconCalls.clear();
    iconError = null;
  }

  @override
  Uint8List? crateApiWorkspaceWorkspaceIcon({
    required String session,
    required String id,
  }) {
    iconCalls.add((session, id));
    if (iconError case final err?) throw err;
    return id.startsWith('missing') ? null : _syntheticPng;
  }
}

Widget _host(
  Widget child, {
  TargetPlatform platform = TargetPlatform.macOS,
  double scale = 1,
  TextDirection direction = TextDirection.ltr,
  Locale? locale,
}) {
  return MaterialApp(
    locale: locale,
    themeAnimationDuration: Duration.zero,
    theme: keeluneTheme(
      brightness: Brightness.light,
      platform: platform,
    ).copyWith(platform: platform),
    home: Directionality(
      textDirection: direction,
      child: MediaQuery(
        data: MediaQueryData(
          size: const Size(800, 600),
          textScaler: TextScaler.linear(scale),
        ),
        child: Scaffold(
          body: Center(child: KFocusVisibility(child: child)),
        ),
      ),
    ),
  );
}

void main() {
  group('keeluneTheme bounded cache', () {
    test('相同参数返回 identical 缓存 ThemeData，包括值相等的 fallback 列表', () {
      final a = keeluneTheme(
        brightness: Brightness.light,
        highContrast: false,
        style: KColorStyle.emerald,
        surfaceMaterial: KSurfaceMaterial.liquid,
        iconPack: KIconPack.solar,
        fontFamily: 'SynthFont',
        fontFamilyFallback: List<String>.of(const ['FallbackA', 'FallbackB']),
        platform: TargetPlatform.linux,
      );
      final b = keeluneTheme(
        brightness: Brightness.light,
        highContrast: false,
        style: KColorStyle.emerald,
        surfaceMaterial: KSurfaceMaterial.liquid,
        iconPack: KIconPack.solar,
        fontFamily: 'SynthFont',
        fontFamilyFallback: const ['FallbackA', 'FallbackB'],
        platform: TargetPlatform.linux,
      );
      expect(identical(a, b), isTrue);

      // 外部修改传入的 fallback 列表不得污染已缓存的 ThemeData。
      final mutable = ['First'];
      final c = keeluneTheme(
        brightness: Brightness.dark,
        fontFamilyFallback: mutable,
      );
      mutable.add('Second');
      final d = keeluneTheme(
        brightness: Brightness.dark,
        fontFamilyFallback: mutable,
      );
      expect(identical(c, d), isFalse);
      expect(c.textTheme.bodyMedium!.fontFamilyFallback, const ['First']);
      expect(d.textTheme.bodyMedium!.fontFamilyFallback, const [
        'First',
        'Second',
      ]);
      final e = keeluneTheme(
        brightness: Brightness.dark,
        fontFamilyFallback: const ['First'],
      );
      expect(identical(c, e), isTrue);
    });

    test('所有外观、对比度、字体与平台输入都参与缓存键区分', () {
      final base = keeluneTheme(
        brightness: Brightness.light,
        highContrast: false,
        style: KColorStyle.ocean,
        surfaceMaterial: KSurfaceMaterial.liquid,
        iconPack: KIconPack.mingcute,
        fontFamily: 'FontA',
        fontFamilyFallback: const ['Fallback1'],
        platform: TargetPlatform.macOS,
      );

      final variants = <String, ThemeData>{
        'brightness': keeluneTheme(
          brightness: Brightness.dark,
          highContrast: false,
          style: KColorStyle.ocean,
          surfaceMaterial: KSurfaceMaterial.liquid,
          iconPack: KIconPack.mingcute,
          fontFamily: 'FontA',
          fontFamilyFallback: const ['Fallback1'],
          platform: TargetPlatform.macOS,
        ),
        'highContrast': keeluneTheme(
          brightness: Brightness.light,
          highContrast: true,
          style: KColorStyle.ocean,
          surfaceMaterial: KSurfaceMaterial.liquid,
          iconPack: KIconPack.mingcute,
          fontFamily: 'FontA',
          fontFamilyFallback: const ['Fallback1'],
          platform: TargetPlatform.macOS,
        ),
        'style': keeluneTheme(
          brightness: Brightness.light,
          highContrast: false,
          style: KColorStyle.violet,
          surfaceMaterial: KSurfaceMaterial.liquid,
          iconPack: KIconPack.mingcute,
          fontFamily: 'FontA',
          fontFamilyFallback: const ['Fallback1'],
          platform: TargetPlatform.macOS,
        ),
        'surfaceMaterial': keeluneTheme(
          brightness: Brightness.light,
          highContrast: false,
          style: KColorStyle.ocean,
          surfaceMaterial: KSurfaceMaterial.standard,
          iconPack: KIconPack.mingcute,
          fontFamily: 'FontA',
          fontFamilyFallback: const ['Fallback1'],
          platform: TargetPlatform.macOS,
        ),
        'iconPack': keeluneTheme(
          brightness: Brightness.light,
          highContrast: false,
          style: KColorStyle.ocean,
          surfaceMaterial: KSurfaceMaterial.liquid,
          iconPack: KIconPack.phosphor,
          fontFamily: 'FontA',
          fontFamilyFallback: const ['Fallback1'],
          platform: TargetPlatform.macOS,
        ),
        'fontFamily': keeluneTheme(
          brightness: Brightness.light,
          highContrast: false,
          style: KColorStyle.ocean,
          surfaceMaterial: KSurfaceMaterial.liquid,
          iconPack: KIconPack.mingcute,
          fontFamily: 'FontB',
          fontFamilyFallback: const ['Fallback1'],
          platform: TargetPlatform.macOS,
        ),
        'fontFamilyNull': keeluneTheme(
          brightness: Brightness.light,
          highContrast: false,
          style: KColorStyle.ocean,
          surfaceMaterial: KSurfaceMaterial.liquid,
          iconPack: KIconPack.mingcute,
          fontFamily: null,
          fontFamilyFallback: const ['Fallback1'],
          platform: TargetPlatform.macOS,
        ),
        'fontFamilyFallbackElement': keeluneTheme(
          brightness: Brightness.light,
          highContrast: false,
          style: KColorStyle.ocean,
          surfaceMaterial: KSurfaceMaterial.liquid,
          iconPack: KIconPack.mingcute,
          fontFamily: 'FontA',
          fontFamilyFallback: const ['Fallback2'],
          platform: TargetPlatform.macOS,
        ),
        'fontFamilyFallbackNull': keeluneTheme(
          brightness: Brightness.light,
          highContrast: false,
          style: KColorStyle.ocean,
          surfaceMaterial: KSurfaceMaterial.liquid,
          iconPack: KIconPack.mingcute,
          fontFamily: 'FontA',
          fontFamilyFallback: null,
          platform: TargetPlatform.macOS,
        ),
        'fontFamilyFallbackEmpty': keeluneTheme(
          brightness: Brightness.light,
          highContrast: false,
          style: KColorStyle.ocean,
          surfaceMaterial: KSurfaceMaterial.liquid,
          iconPack: KIconPack.mingcute,
          fontFamily: 'FontA',
          fontFamilyFallback: const [],
          platform: TargetPlatform.macOS,
        ),
        'platformAndroid': keeluneTheme(
          brightness: Brightness.light,
          highContrast: false,
          style: KColorStyle.ocean,
          surfaceMaterial: KSurfaceMaterial.liquid,
          iconPack: KIconPack.mingcute,
          fontFamily: 'FontA',
          fontFamilyFallback: const ['Fallback1'],
          platform: TargetPlatform.android,
        ),
      };

      for (final MapEntry(key: label, value: candidate) in variants.entries) {
        expect(identical(base, candidate), isFalse, reason: label);
      }
      expect(
        identical(
          variants['fontFamilyFallbackNull'],
          variants['fontFamilyFallbackEmpty'],
        ),
        isFalse,
      );
      expect(
        identical(
          base,
          keeluneTheme(
            brightness: Brightness.light,
            highContrast: false,
            style: KColorStyle.ocean,
            surfaceMaterial: KSurfaceMaterial.liquid,
            iconPack: KIconPack.mingcute,
            fontFamily: 'FontA',
            fontFamilyFallback: const ['Fallback1'],
            platform: null,
          ),
        ),
        defaultTargetPlatform == TargetPlatform.macOS,
      );
    });

    testWidgets(
      'effectivePlatform resolves platform ?? defaultTargetPlatform for cache key, ThemeData.platform, and KUi.touch',
      (t) async {
        addTearDown(() => debugDefaultTargetPlatformOverride = null);

        debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
        final macTheme = keeluneTheme(brightness: Brightness.light);
        expect(macTheme.platform, TargetPlatform.macOS);
        expect(
          macTheme.filledButtonTheme.style!.minimumSize!.resolve({})!.height,
          KControlMetrics.pointer.target,
        );

        debugDefaultTargetPlatformOverride = TargetPlatform.android;
        final androidOverrideTheme = keeluneTheme(brightness: Brightness.light);
        expect(identical(macTheme, androidOverrideTheme), isFalse);
        expect(androidOverrideTheme.platform, TargetPlatform.android);
        expect(
          androidOverrideTheme.filledButtonTheme.style!.minimumSize!
              .resolve({})!
              .height,
          KControlMetrics.touch.target,
        );

        final explicitAndroidTheme = keeluneTheme(
          brightness: Brightness.light,
          platform: TargetPlatform.android,
        );
        expect(explicitAndroidTheme.platform, TargetPlatform.android);
        expect(identical(androidOverrideTheme, explicitAndroidTheme), isTrue);

        // Theme(data: explicitAndroidTheme) without .copyWith(platform: ...) must drive KUi.touch.
        debugDefaultTargetPlatformOverride = TargetPlatform.macOS;
        late KUi observedUi;
        await t.pumpWidget(
          MaterialApp(
            theme: explicitAndroidTheme,
            home: Scaffold(
              body: Builder(
                builder: (context) {
                  observedUi = KUi.of(context);
                  return const SizedBox.shrink();
                },
              ),
            ),
          ),
        );
        expect(observedUi.touch, isTrue);
        expect(observedUi.metrics.target, KControlMetrics.touch.target);
      },
    );

    test('缓存上限不超过 32 项且会淘汰最久未使用的条目', () {
      final first = keeluneTheme(
        brightness: Brightness.light,
        fontFamily: 'EvictFont0',
      );
      for (var i = 1; i <= 40; i++) {
        keeluneTheme(brightness: Brightness.light, fontFamily: 'EvictFont$i');
      }
      final latestA = keeluneTheme(
        brightness: Brightness.light,
        fontFamily: 'EvictFont40',
      );
      final latestB = keeluneTheme(
        brightness: Brightness.light,
        fontFamily: 'EvictFont40',
      );
      expect(identical(latestA, latestB), isTrue);

      final reBuiltFirst = keeluneTheme(
        brightness: Brightness.light,
        fontFamily: 'EvictFont0',
      );
      expect(identical(first, reBuiltFirst), isFalse);
    });
  });

  group('KSwitchRow & KCompactSwitch lightweight pressable', () {
    testWidgets('不使用 InkWell 和 Material，保留键盘激活、焦点环、悬停按压和禁用保护', (t) async {
      var rowValue = false;
      var compactValue = false;
      var enabled = true;
      final rowFocus = FocusNode();
      addTearDown(rowFocus.dispose);

      Widget buildTree() => _host(
        StatefulBuilder(
          builder: (_, setState) => Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              KSwitchRow(
                key: const Key('test-switch-row'),
                focusNode: rowFocus,
                title: '自动锁定',
                subtitle: '闲置后锁定密码库',
                value: rowValue,
                onChanged: enabled ? (v) => setState(() => rowValue = v) : null,
              ),
              KCompactSwitch(
                key: const Key('test-compact-switch'),
                label: '保护字段',
                value: compactValue,
                onChanged: enabled
                    ? (v) => setState(() => compactValue = v)
                    : null,
              ),
            ],
          ),
        ),
      );

      await t.pumpWidget(buildTree());

      final rowFinder = find.byKey(const Key('test-switch-row'));
      final compactFinder = find.byKey(const Key('test-compact-switch'));

      expect(
        find.descendant(of: rowFinder, matching: find.byType(InkWell)),
        findsNothing,
      );
      expect(
        find.descendant(of: rowFinder, matching: find.byType(Material)),
        findsNothing,
      );
      expect(
        find.descendant(of: compactFinder, matching: find.byType(InkWell)),
        findsNothing,
      );
      expect(
        find.descendant(of: compactFinder, matching: find.byType(Material)),
        findsNothing,
      );

      // 读屏语义完整保留。
      final rowSem = find.semantics.byLabel('自动锁定');
      expect(rowSem, findsOne);
      expect(rowSem.evaluate().single.hint, '闲置后锁定密码库');
      expect(
        rowSem.evaluate().single.flagsCollection.isToggled,
        Tristate.isFalse,
      );
      expect(
        rowSem.evaluate().single.flagsCollection.isEnabled,
        Tristate.isTrue,
      );

      final compactSem = find.semantics.byLabel('保护字段');
      expect(compactSem, findsOne);
      expect(
        compactSem.evaluate().single.flagsCollection.isToggled,
        Tristate.isFalse,
      );

      // 点击触发切换，且指针点击不显示键盘焦点环。
      await t.tap(rowFinder);
      await t.pumpAndSettle();
      expect(rowValue, isTrue);
      expect(
        find.descendant(
          of: rowFinder,
          matching: find.byKey(const Key('k-focus-ring')),
        ),
        findsNothing,
      );

      // 鼠标悬停与按压叠加色变化。
      Color? rowFill() {
        final boxes = t.widgetList<DecoratedBox>(
          find.descendant(of: rowFinder, matching: find.byType(DecoratedBox)),
        );
        return (boxes.first.decoration as BoxDecoration).color;
      }

      final restColor = rowFill();
      final mouse = await t.createGesture(kind: PointerDeviceKind.mouse);
      await mouse.addPointer(location: Offset.zero);
      addTearDown(mouse.removePointer);
      await mouse.moveTo(t.getCenter(rowFinder));
      await t.pump();
      final hoverColor = rowFill();
      expect(hoverColor, isNot(restColor));
      await mouse.down(t.getCenter(rowFinder));
      await t.pump();
      expect(rowFill(), isNot(hoverColor));
      await mouse.up();
      await mouse.moveTo(const Offset(2, 2));
      await t.pumpAndSettle();

      // 键盘 Tab 聚焦后显示焦点环，Space / Enter 都能触发 ActivateIntent。
      FocusManager.instance.primaryFocus?.unfocus();
      await t.pump();
      await t.sendKeyEvent(LogicalKeyboardKey.tab);
      await t.pump();
      expect(rowFocus.hasFocus, isTrue);
      expect(
        find.descendant(
          of: rowFinder,
          matching: find.byKey(const Key('k-focus-ring')),
        ),
        findsOneWidget,
      );

      final valueBeforeSpace = rowValue;
      await t.sendKeyEvent(LogicalKeyboardKey.space);
      await t.pumpAndSettle();
      expect(rowValue, !valueBeforeSpace);

      await t.sendKeyEvent(LogicalKeyboardKey.enter);
      await t.pumpAndSettle();
      expect(rowValue, valueBeforeSpace);

      // Tab 到 KCompactSwitch 并用 Enter 激活。
      await t.sendKeyEvent(LogicalKeyboardKey.tab);
      await t.pump();
      expect(
        find.descendant(
          of: compactFinder,
          matching: find.byKey(const Key('k-focus-ring')),
        ),
        findsOneWidget,
      );
      await t.sendKeyEvent(LogicalKeyboardKey.enter);
      await t.pumpAndSettle();
      expect(compactValue, isTrue);
      expect(
        compactSem.evaluate().single.flagsCollection.isToggled,
        Tristate.isTrue,
      );

      // 禁用状态下不响应悬停、点击、键盘与读屏操作。
      enabled = false;
      await t.pumpWidget(buildTree());
      await t.pumpAndSettle();
      expect(
        rowSem.evaluate().single.flagsCollection.isEnabled,
        Tristate.isFalse,
      );
      expect(
        rowSem.evaluate().single.getSemanticsData().hasAction(
          SemanticsAction.tap,
        ),
        isFalse,
      );
      expect(
        compactSem.evaluate().single.flagsCollection.isEnabled,
        Tristate.isFalse,
      );
      expect(
        compactSem.evaluate().single.getSemanticsData().hasAction(
          SemanticsAction.tap,
        ),
        isFalse,
      );

      final disabledRest = rowFill();
      await mouse.moveTo(t.getCenter(rowFinder));
      await t.pump();
      expect(rowFill(), disabledRest);

      final savedRow = rowValue;
      final savedCompact = compactValue;
      await t.tap(rowFinder);
      await t.tap(compactFinder);
      await t.sendKeyEvent(LogicalKeyboardKey.space);
      await t.sendKeyEvent(LogicalKeyboardKey.enter);
      await t.pumpAndSettle();
      expect(rowValue, savedRow);
      expect(compactValue, savedCompact);
    });
  });

  group('TextPainter bounded caches', () {
    testWidgets('KFileNameText 无界快速路径与窄宽度中部省略及缓存键区分', (t) async {
      const longName = 'production-vault-backup-name-2026.kdbx';
      const style = TextStyle(fontSize: 13);

      // 无界约束直接保留原名。
      await t.pumpWidget(
        _host(
          const UnconstrainedBox(child: KFileNameText(longName, style: style)),
        ),
      );
      expect(find.text(longName), findsOneWidget);

      // 窄宽度中部省略且保留扩展名，读屏保留完整名称。
      Future<String?> renderWidth(
        double width, {
        double scale = 1,
        TextDirection direction = TextDirection.ltr,
        Locale? locale,
        String file = longName,
      }) async {
        await t.pumpWidget(
          _host(
            SizedBox(
              width: width,
              child: KFileNameText(file, style: style),
            ),
            scale: scale,
            direction: direction,
            locale: locale,
          ),
        );
        return t.widget<Text>(find.byType(Text)).data;
      }

      final narrowText = await renderWidth(120);
      expect(narrowText, isNotNull);
      expect(narrowText, isNot(longName));
      expect(narrowText, contains('…'));
      expect(narrowText, endsWith('.kdbx'));
      expect(find.bySemanticsLabel(longName), findsOneWidget);

      // 缩放变大应进一步缩短或调整结果（验证 textScaler 在键内）。
      final scaledText = await renderWidth(120, scale: 2.0);
      expect(scaledText!.length, lessThanOrEqualTo(narrowText!.length));
      expect(scaledText, contains('…'));

      // 放宽宽度则可完整显示（验证 width 在键内）。
      expect(await renderWidth(600), longName);
      // 再次命中原窄宽度缓存。
      expect(await renderWidth(120), narrowText);

      // 超过 128 项淘汰仍保持确定性结果。
      for (var i = 0; i < 140; i++) {
        await renderWidth(120, file: 'synthetic-archive-file-$i.kdbx');
      }
      expect(await renderWidth(120), narrowText);

      // 卸载后再挂载（及无全局静态缓存保留敏感文件名）仍正确渲染且不滞留。
      await t.pumpWidget(_host(const SizedBox.shrink()));
      await t.pumpAndSettle();
      expect(await renderWidth(120, file: 'after-dispose.kdbx'), isNotEmpty);

      final fileButtonSrc = File('lib/ui/src/k_file_button.dart').existsSync()
          ? File('lib/ui/src/k_file_button.dart')
          : File('app/lib/ui/src/k_file_button.dart');
      final fileButtonContent = fileButtonSrc.readAsStringSync();
      expect(fileButtonContent, isNot(contains('final _fileNameCache')));
      expect(fileButtonContent, isNot(contains('static final _fileNameCache')));
      expect(fileButtonContent, contains('void dispose()'));
    });

    testWidgets('KConfirmation 紧凑双按钮宽度缓存随文本、字号缩放和方向更新', (t) async {
      t.view
        ..devicePixelRatio = 1
        ..physicalSize = const Size(390, 700);
      addTearDown(t.view.reset);

      Future<void> show({
        required double scale,
        required String actionLabel,
        TextDirection direction = TextDirection.ltr,
      }) async {
        await t.pumpWidget(
          MaterialApp(
            theme: keeluneTheme(
              brightness: Brightness.light,
              platform: TargetPlatform.iOS,
            ).copyWith(platform: TargetPlatform.iOS),
            home: Directionality(
              textDirection: direction,
              child: MediaQuery(
                data: MediaQueryData(
                  size: const Size(390, 700),
                  textScaler: TextScaler.linear(scale),
                ),
                child: Scaffold(
                  body: KConfirmation(
                    title: '确认操作？',
                    action: actionLabel,
                    onAction: () {},
                    cancel: '取消',
                    onCancel: () {},
                  ),
                ),
              ),
            ),
          ),
        );
        await t.pumpAndSettle();
      }

      await show(scale: 1.0, actionLabel: '移入回收站');
      final surface = t.getRect(find.byType(KGlassSurface));
      final cancel = t.getRect(find.widgetWithText(KButton, '取消'));
      final confirm = t.getRect(find.widgetWithText(KButton, '移入回收站'));
      expect(cancel.top, confirm.top);
      expect(cancel.width, closeTo(confirm.width, 0.5));
      expect(cancel.left - surface.left, KControlMetrics.touch.pageInset);
      expect(surface.right - confirm.right, KControlMetrics.touch.pageInset);

      // 超过 64 项缓存键后，短文案与超宽缩放文案仍各自得出正确排版。
      for (var i = 0; i < 70; i++) {
        await show(scale: 1.0, actionLabel: '确认项$i');
      }
      await show(scale: 2.0, actionLabel: '移入回收站并彻底清理历史记录');
      expect(
        t.getRect(find.widgetWithText(KButton, '取消')).top,
        greaterThan(
          t.getRect(find.widgetWithText(KButton, '移入回收站并彻底清理历史记录')).bottom,
        ),
      );
      await show(
        scale: 1.0,
        actionLabel: '移入回收站',
        direction: TextDirection.rtl,
      );
      expect(
        t.getRect(find.widgetWithText(KButton, '取消')).top,
        t.getRect(find.widgetWithText(KButton, '移入回收站')).top,
      );
    });

    testWidgets('WorkspaceEntryIdentity 预留操作宽度缓存跨平台、字号和文本方向一致', (t) async {
      Future<double> actionsWidth({
        required TargetPlatform platform,
        required double scale,
        required TextDirection direction,
      }) async {
        await t.pumpWidget(
          _host(
            SizedBox(
              width: 420,
              child: WorkspaceEntryIdentity(
                badge: const SizedBox.square(dimension: 40),
                title: const Text('合成条目'),
                actions: const SizedBox(key: Key('identity-actions')),
              ),
            ),
            platform: platform,
            scale: scale,
            direction: direction,
          ),
        );
        return t.getSize(find.byKey(const Key('identity-actions'))).width;
      }

      final macNormal = await actionsWidth(
        platform: TargetPlatform.macOS,
        scale: 1.0,
        direction: TextDirection.ltr,
      );
      final macNormalAgain = await actionsWidth(
        platform: TargetPlatform.macOS,
        scale: 1.0,
        direction: TextDirection.ltr,
      );
      expect(macNormalAgain, macNormal);

      final macScaled = await actionsWidth(
        platform: TargetPlatform.macOS,
        scale: 1.8,
        direction: TextDirection.ltr,
      );
      expect(macScaled, greaterThan(macNormal));

      final iosNormal = await actionsWidth(
        platform: TargetPlatform.iOS,
        scale: 1.0,
        direction: TextDirection.rtl,
      );
      expect(iosNormal, greaterThan(macNormal));

      // 超过 32 项后重新读取仍得出相同宽度。
      for (var i = 1; i <= 40; i++) {
        await actionsWidth(
          platform: TargetPlatform.macOS,
          scale: 1.0 + i * 0.02,
          direction: TextDirection.ltr,
        );
      }
      expect(
        await actionsWidth(
          platform: TargetPlatform.macOS,
          scale: 1.0,
          direction: TextDirection.ltr,
        ),
        macNormal,
      );
    });
  });

  group('EntryBadge async workspaceIcon offload', () {
    final spy = _IconSpyApi();
    setUpAll(() => RustLib.initMock(api: spy));
    setUp(spy.resetSpy);

    testWidgets('缓存未命中时不在 initState / didUpdateWidget 同步阻塞，命中时同步渲染', (t) async {
      var callsDuringMount = -1;
      final entryA = browseEntry(
        id: 'aurora-a',
        title: 'Aurora A',
        groupId: 'root',
        groupName: '根群组',
        customIconId: 'icon-a',
        titleSection: 'A',
      );
      final entryB = browseEntry(
        id: 'aurora-b',
        title: 'Aurora B',
        groupId: 'root',
        groupName: '根群组',
        customIconId: 'icon-b',
        titleSection: 'B',
      );

      await t.pumpWidget(
        _host(
          Row(
            children: [
              EntryBadge(
                key: const Key('badge-1'),
                entry: entryA,
                visibleTitle: entryA.title,
                session: 'session-1',
              ),
              Builder(
                builder: (_) {
                  callsDuringMount = spy.iconCalls.length;
                  return const SizedBox.shrink();
                },
              ),
            ],
          ),
        ),
      );

      // initState 完成后的同一构建帧中尚未同步调用 workspaceIcon。
      expect(callsDuringMount, 0);

      // microtask 执行并触发重建后显示 MemoryImage。
      await t.pumpAndSettle();
      expect(spy.iconCalls, [('session-1', 'aurora-a')]);
      expect(
        find.descendant(
          of: find.byKey(const Key('badge-1')),
          matching: find.byType(Image),
        ),
        findsOneWidget,
      );

      // 第二次挂载同一 (session, id, iconId) 同步命中缓存，零新增 Rust 调用且首帧即有 Image。
      var callsDuringHit = -1;
      await t.pumpWidget(
        _host(
          Row(
            children: [
              EntryBadge(
                key: const Key('badge-1'),
                entry: entryA,
                visibleTitle: entryA.title,
                session: 'session-1',
              ),
              EntryBadge(
                key: const Key('badge-2'),
                entry: entryA,
                visibleTitle: entryA.title,
                session: 'session-1',
              ),
              Builder(
                builder: (_) {
                  callsDuringHit = spy.iconCalls.length;
                  return const SizedBox.shrink();
                },
              ),
            ],
          ),
        ),
      );
      expect(callsDuringHit, 1);
      expect(
        find.descendant(
          of: find.byKey(const Key('badge-2')),
          matching: find.byType(Image),
        ),
        findsOneWidget,
      );

      // didUpdateWidget 切换到未缓存条目时也不在同步阶段调用 workspaceIcon。
      var callsDuringUpdate = -1;
      await t.pumpWidget(
        _host(
          Row(
            children: [
              EntryBadge(
                key: const Key('badge-1'),
                entry: entryB,
                visibleTitle: entryB.title,
                session: 'session-1',
              ),
              Builder(
                builder: (_) {
                  callsDuringUpdate = spy.iconCalls.length;
                  return const SizedBox.shrink();
                },
              ),
            ],
          ),
        ),
      );
      expect(callsDuringUpdate, 1);
      await t.pumpAndSettle();
      expect(spy.iconCalls, [
        ('session-1', 'aurora-a'),
        ('session-1', 'aurora-b'),
      ]);
      expect(
        find.descendant(
          of: find.byKey(const Key('badge-1')),
          matching: find.byType(Image),
        ),
        findsOneWidget,
      );

      // 切换 session 会重置缓存。
      await t.pumpWidget(
        _host(
          EntryBadge(
            key: const Key('badge-1'),
            entry: entryA,
            visibleTitle: entryA.title,
            session: 'session-2',
          ),
        ),
      );
      await t.pumpAndSettle();
      expect(spy.iconCalls.last, ('session-2', 'aurora-a'));

      // 全部 EntryBadge 卸载后清空缓存，再次挂载会重新读取。
      await t.pumpWidget(_host(const SizedBox.shrink()));
      await t.pumpAndSettle();
      final countAfterUnmount = spy.iconCalls.length;
      await t.pumpWidget(
        _host(
          EntryBadge(
            key: const Key('badge-1'),
            entry: entryA,
            visibleTitle: entryA.title,
            session: 'session-2',
          ),
        ),
      );
      await t.pumpAndSettle();
      expect(spy.iconCalls.length, countAfterUnmount + 1);
    });

    testWidgets('OpenErrorView 异常被安全吞掉并保留占位图形，销毁后不触发失效 setState', (t) async {
      spy.iconError = OpenErrorView.notFound;
      final entryErr = browseEntry(
        id: 'aurora-err',
        title: 'Err',
        groupId: 'root',
        groupName: '根群组',
        customIconId: 'icon-err',
        titleSection: 'E',
      );
      await t.pumpWidget(
        _host(
          EntryBadge(
            entry: entryErr,
            visibleTitle: entryErr.title,
            session: 'session-err',
          ),
        ),
      );
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
      expect(find.byType(Image), findsNothing);
      expect(find.text('E'), findsOneWidget);

      // 立即卸载组件后运行 microtask，不抛异常。
      spy.iconError = null;
      await t.pumpWidget(
        _host(
          EntryBadge(
            entry: browseEntry(
              id: 'aurora-disposed',
              title: 'Disposed',
              groupId: 'root',
              groupName: '根群组',
              customIconId: 'icon-disposed',
              titleSection: 'D',
            ),
            visibleTitle: 'Disposed',
            session: 'session-disposed',
          ),
        ),
      );
      await t.pumpWidget(_host(const SizedBox.shrink()));
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
    });
  });

  group('ui.dart export narrowing', () {
    test('隐藏内部符号 KInput 与 KToastAction，保留公共组件导出', () {
      final uiFile = File('lib/ui/ui.dart').existsSync()
          ? File('lib/ui/ui.dart')
          : File('app/lib/ui/ui.dart');
      final content = uiFile.readAsStringSync();
      expect(
        RegExp(r"export\s+'src/k_context\.dart'\s+hide\s+[^;]*\bKInput\b[^;]*;")
            .hasMatch(content),
        isTrue,
      );
      expect(
        RegExp(
          r"export\s+'src/k_toast\.dart'\s+hide\s+[^;]*\bKToastAction\b[^;]*;",
        ).hasMatch(content),
        isTrue,
      );

      // 确认公共导出仍然可用。
      expect(KUi.of, isNotNull);
      expect(KStatusToast.show, isNotNull);
      expect(KSwitchRow, isNotNull);
      expect(KCompactSwitch, isNotNull);
      expect(KFileButton, isNotNull);
      expect(KFileNameText, isNotNull);
      expect(KConfirmation, isNotNull);
    });
  });

  group('KConfirmationController.dismiss', () {
    testWidgets(
      'dismiss removes mounted route, clears state for immediate reopen, and keeps old ask from clearing new route',
      (t) async {
        final controller = KConfirmationController();
        addTearDown(controller.dispose);
        late BuildContext hostContext;

        await t.pumpWidget(
          MaterialApp(
            theme: keeluneTheme(brightness: Brightness.light),
            home: Scaffold(
              body: Builder(
                builder: (context) {
                  hostContext = context;
                  return const Text('autofill-host');
                },
              ),
            ),
          ),
        );

        final firstAsk = controller.ask(
          hostContext,
          title: '确认一',
          action: '允许',
        );
        await t.pumpAndSettle();
        expect(find.text('确认一'), findsOneWidget);

        // Concurrent ask while first route is open returns false without stacking.
        expect(
          await controller.ask(hostContext, title: '并发拒绝', action: '允许'),
          isFalse,
        );
        expect(find.text('并发拒绝'), findsNothing);

        // Dismiss old route and immediately reopen a new confirmation in the same turn.
        controller.dismiss();
        final secondAsk = controller.ask(
          hostContext,
          title: '确认二',
          action: '继续',
        );
        await t.pumpAndSettle();

        expect(await firstAsk, isFalse);
        expect(find.text('确认一'), findsNothing);
        expect(find.text('确认二'), findsOneWidget);

        // If old ask's finally clobbered _route, a concurrent third ask would open another dialog!
        expect(
          await controller.ask(hostContext, title: '确认三', action: '阻止'),
          isFalse,
        );
        expect(find.text('确认三'), findsNothing);

        // Dismiss second route and verify clean removal + reopening works.
        controller.dismiss();
        await t.pumpAndSettle();
        expect(await secondAsk, isFalse);
        expect(find.text('确认二'), findsNothing);

        // Calling dismiss when idle or after navigator unmounts is safe.
        controller.dismiss();
        final thirdAsk = controller.ask(
          hostContext,
          title: '卸载保护',
          action: '确认',
        );
        await t.pumpAndSettle();
        await t.pumpWidget(const SizedBox.shrink());
        controller.dismiss();
        expect(await thirdAsk, isFalse);
      },
    );
  });
}
