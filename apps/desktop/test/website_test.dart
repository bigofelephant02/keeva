import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keeplune/main.dart';

import 'editing_test.dart' show SyntheticCore, prepare;
import 'secure_input_test.dart' show InputHost;

class WebsiteCore extends SyntheticCore {
  int launches = 0, fieldReads = 0;
  Map? launchArguments;
  Completer<Object?>? pendingLaunch;
  bool rejectAddress = false;
  bool protectURL = true;
  int windowRequest = 0, rejectedFrames = 0;
  bool rejectFirstFrame = false;
  final presentedFrames = <Map>[];
  @override
  Future<Object?> handle(MethodCall call) async {
    if (call.method == 'prepareWindow') {
      final args = call.arguments as Map;
      return {
        'id': 'synthetic-window-${++windowRequest}',
        'compact': args['compact'],
      };
    }
    if (call.method == 'presentWindow') {
      final args = call.arguments as Map;
      presentedFrames.add(args);
      if (rejectFirstFrame && args['compact'] == false && rejectedFrames++ == 0)
        return false;
      return true;
    }
    if (call.method == 'detail') {
      return jsonEncode({
        'epoch': 1,
        'fields': [
          {'name': 'Title', 'protected': false},
          {'name': 'URL', 'protected': protectURL},
        ],
      });
    }
    if (call.method == 'field') {
      fieldReads++;
      return jsonEncode({
        'epoch': 1,
        'value': 'https://synthetic.example/login',
      });
    }
    if (call.method == 'openURL') {
      launches++;
      launchArguments = call.arguments as Map;
      if (rejectAddress) {
        throw PlatformException(
          code: 'website',
          message: '仅支持打开 http:// 或 https:// 网址',
        );
      }
      return pendingLaunch?.future ?? true;
    }
    return super.handle(call);
  }
}

void main() {
  for (final readOnly in [false, true]) {
    testWidgets(
      'macOS inspector action icons share one center: readOnly=$readOnly',
      (tester) async {
        final host = InputHost()..install();
        addTearDown(host.uninstall);
        final core = WebsiteCore()
          ..readOnly = readOnly
          ..rejectFirstFrame = !readOnly;
        tester.view.physicalSize = const Size(1120, 760);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(coreChannel, core.handle);
        await tester.pumpWidget(const KeepluneApp());
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('open')));
        await tester.pumpAndSettle();
        final passwordSlot = host.slots.lastWhere(
          (slot) => slot.type == 'dev.keeplune/secure-input',
        );
        await host.event(passwordSlot, 'changed', {
          'revision': 2,
          'value': 'synthetic-only',
        });
        await host.event(passwordSlot, 'submitted');
        await tester.pumpAndSettle();
        await tester.tap(find.text('Synthetic title'));
        await tester.pumpAndSettle();
        expect(
          core.presentedFrames.any(
            (frame) =>
                frame['compact'] == false &&
                frame['width'] == 1120 &&
                frame['height'] == 760,
          ),
          isTrue,
        );
        if (!readOnly)
          expect(
            core.presentedFrames
                .where((frame) => frame['compact'] == false)
                .length,
            greaterThanOrEqualTo(2),
          );
        final favorite = find.descendant(
          of: find.byKey(const Key('favorite-entry')),
          matching: find.byType(Icon),
        );
        final edit = find.descendant(
          of: find.byKey(const Key('edit-entry-workspace')),
          matching: find.byType(Icon),
        );
        expect(
          tester.getCenter(edit).dy,
          closeTo(tester.getCenter(favorite).dy, 0.5),
        );
        final more = find.descendant(
          of: find.byKey(const Key('entry-more-actions')),
          matching: find.byType(Icon),
        );
        expect(
          tester.getCenter(more).dy,
          closeTo(tester.getCenter(favorite).dy, 0.5),
        );
        await tester.pumpWidget(const SizedBox.shrink());
      },
      variant: TargetPlatformVariant.only(TargetPlatform.macOS),
    );
  }

  testWidgets(
    'ordinary URL is visible without reveal and survives reveal timeout',
    (tester) async {
      final core = WebsiteCore()..protectURL = false;
      await prepare(tester, core);
      expect(find.text('https://synthetic.example/login'), findsOneWidget);
      expect(core.fieldReads, 1);
      expect(
        find.byWidgetPredicate(
          (widget) => widget is Icon && widget.semanticLabel == '查看网址',
        ),
        findsNothing,
      );
      await tester.pump(const Duration(seconds: 31));
      expect(find.text('https://synthetic.example/login'), findsOneWidget);
      await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .handlePlatformMessage(
            coreChannel.name,
            const StandardMethodCodec().encodeMethodCall(
              const MethodCall('locked'),
            ),
            (_) {},
          );
      await tester.pumpAndSettle();
      expect(find.text('https://synthetic.example/login'), findsNothing);
    },
  );

  testWidgets('read-only entry retains a discoverable disabled edit action', (
    tester,
  ) async {
    final core = WebsiteCore()..readOnly = true;
    await prepare(tester, core);
    final edit = find.byKey(const Key('edit-entry-workspace'));
    expect(edit, findsOneWidget);
    expect(tester.widget<TextButton>(edit).onPressed, isNull);
    expect(find.byTooltip('当前密码库为只读，无法编辑条目'), findsOneWidget);
  });

  testWidgets('website action sends identity only and reads no value into UI', (
    tester,
  ) async {
    final core = WebsiteCore()..readOnly = true;
    await prepare(tester, core);
    tester.view.physicalSize = const Size(900, 640);
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    await tester.tap(find.byKey(const Key('open-entry-url')));
    await tester.pumpAndSettle();
    expect(core.launches, 1);
    expect(core.launchArguments?['handle'], 1);
    expect(core.launchArguments?['epoch'], 1);
    expect(core.launchArguments?['id'], isNotEmpty);
    for (final key in ['url', 'value', 'field']) {
      expect(core.launchArguments!.containsKey(key), isFalse);
    }
    expect(core.fieldReads, 0);
  });

  testWidgets(
    'in-flight website action prevents duplicate launch and recovers',
    (tester) async {
      final core = WebsiteCore()..pendingLaunch = Completer<Object?>();
      await prepare(tester, core);
      await tester.tap(find.byKey(const Key('open-entry-url')));
      await tester.pump();
      expect(core.launches, 1);
      expect(
        tester
            .widget<IconButton>(find.byKey(const Key('open-entry-url')))
            .onPressed,
        isNull,
      );
      core.pendingLaunch!.complete(true);
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<IconButton>(find.byKey(const Key('open-entry-url')))
            .onPressed,
        isNotNull,
      );
      expect(core.fieldReads, 0);
    },
  );

  testWidgets('unsupported address reports an actionable error', (
    tester,
  ) async {
    final core = WebsiteCore()..rejectAddress = true;
    await prepare(tester, core);
    await tester.tap(find.byKey(const Key('open-entry-url')));
    await tester.pumpAndSettle();
    expect(find.text('仅支持打开 http:// 或 https:// 网址'), findsOneWidget);
    expect(core.fieldReads, 0);
  });

  testWidgets('late website failure after lock cannot reopen detail or error', (
    tester,
  ) async {
    final core = WebsiteCore()..pendingLaunch = Completer<Object?>();
    await prepare(tester, core);
    await tester.tap(find.byKey(const Key('open-entry-url')));
    await tester.pump();
    await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .handlePlatformMessage(
          coreChannel.name,
          const StandardMethodCodec().encodeMethodCall(
            const MethodCall('locked'),
          ),
          (_) {},
        );
    await tester.pumpAndSettle();
    core.pendingLaunch!.completeError(
      PlatformException(code: 'website', message: 'late website failure'),
    );
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('open-entry-url')), findsNothing);
    expect(find.text('late website failure'), findsNothing);
    expect(core.fieldReads, 0);
  });
}
