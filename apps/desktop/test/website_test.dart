import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keeplune/application/entry_website_action.dart';
import 'package:keeplune/application/vault_workspace_access.dart';
import 'package:keeplune/main.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:keeplune/platform/composition.dart';

import 'editing_test.dart' show SyntheticCore, prepare;
import 'secure_input_test.dart' show InputHost;
import 'synthetic_macos_host.dart';

class WebsiteCore extends SyntheticCore {
  int launches = 0, fieldReads = 0;
  Map? launchArguments, prepareArguments;
  int preparations = 0;
  Completer<Object?>? pendingPrepare;
  Completer<Object?>? pendingLaunch;
  bool rejectAddress = false;
  bool protectURL = true;
  final geometryCalls = <String>[];
  @override
  Future<Object?> handle(MethodCall call) async {
    if (call.method == 'prepareWindow' || call.method == 'presentWindow') {
      geometryCalls.add(call.method);
      return null;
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
    if (call.method == 'syntheticEntryField') {
      fieldReads++;
      return jsonEncode({
        'epoch': 1,
        'value': 'https://synthetic.example/login',
      });
    }
    if (call.method == 'syntheticPrepareWebsite') {
      preparations++;
      prepareArguments = call.arguments as Map;
      if (prepareArguments?['revision'] != historyRevision) {
        throw PlatformException(code: 'core_10', message: 'not forwarded');
      }
      return pendingPrepare?.future ??
          jsonEncode({
            'epoch': 1,
            'revision': historyRevision,
            'launchToken': 99,
          });
    }
    if (call.method == 'openPreparedWebsite') {
      launchArguments = call.arguments as Map;
      launches++;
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

class _PendingWebsiteAccess implements VaultWorkspaceAccess {
  final requests = <(bool Function(), Completer<bool>)>[];

  @override
  Future<bool> openWebsite(
    String id,
    int revision, {
    required bool Function() isSelected,
  }) {
    final result = Completer<bool>();
    requests.add((isSelected, result));
    return result.future;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  test('a retired launch cannot clear or report failure over a new launch', () async {
    final action = EntryWebsiteAction();
    final access = _PendingWebsiteAccess();
    final errors = <PlatformException>[];
    var selection = 'old';
    Future<void> open(String id) => action.open(
      access: access,
      id: id,
      revision: 1,
      isCurrent: () => selection == id,
      onChanged: () {},
      onFailure: errors.add,
    );

    final old = open('old');
    selection = 'new';
    final current = open('new');
    expect(access.requests.first.$1(), isFalse);
    access.requests.first.$2.completeError(PlatformException(code: 'website'));
    await old;
    expect(action.busy, isTrue);
    expect(errors, isEmpty);

    access.requests.last.$2.complete(true);
    await current;
    expect(action.busy, isFalse);
  });

  test('a current launch rejected by the browser reports a failure', () async {
    final action = EntryWebsiteAction();
    final access = _PendingWebsiteAccess();
    final errors = <PlatformException>[];
    final opened = action.open(
      access: access,
      id: 'entry',
      revision: 1,
      isCurrent: () => true,
      onChanged: () {},
      onFailure: errors.add,
    );

    access.requests.single.$2.complete(false);
    await opened;
    expect(errors.single.code, 'website');
    expect(action.busy, isFalse);
  });

  for (final readOnly in [false, true]) {
    testWidgets(
      'macOS inspector action icons share one center: readOnly=$readOnly',
      (tester) async {
        final host = InputHost()..install();
        addTearDown(host.uninstall);
        final core = WebsiteCore()..readOnly = readOnly;
        tester.view.physicalSize = const Size(1120, 760);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(coreChannel, core.handle);
        await tester.pumpWidget(ProviderScope(
          overrides: [platformServicesProvider.overrideWithValue(syntheticMacosHost(nativeInputs: true))],
          child: KeepluneApp(home: buildVaultWindow()),
        ));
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
        expect(find.byKey(const Key('error')), findsNothing);
        await tester.tap(find.byKey(const Key('entry-0')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('workspace-sidebar')), findsOneWidget);
        expect(find.byKey(const Key('new-entry')), readOnly ? findsNothing : findsOneWidget);
        expect(core.geometryCalls, isEmpty);
        final favorite = find.descendant(
          of: find.byKey(const Key('favorite-entry')),
          matching: find.byType(Icon),
        );
        final edit = find.byKey(const Key('edit-entry-workspace'));
        if (readOnly) {
          expect(edit, findsNothing);
        } else {
          expect(tester.getCenter(edit).dy, closeTo(tester.getCenter(favorite).dy, 0.5));
        }
        final more = find.descendant(
          of: find.byKey(const Key('entry-more-actions')),
          matching: find.byType(Icon),
        );
        expect(
          tester.getCenter(more).dy,
          closeTo(tester.getCenter(favorite).dy, 0.5),
        );
        await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .handlePlatformMessage(
              coreChannel.name,
              const StandardMethodCodec().encodeMethodCall(
                const MethodCall('locked'),
              ),
              (_) {},
            );
        await tester.pumpAndSettle();
        expect(core.geometryCalls, isEmpty);
        expect(find.byKey(const Key('unlock')), findsOneWidget);
        expect(
          tester.getCenter(find.byKey(const Key('unlock'))).dx,
          closeTo(560, 1),
        );
        tester.view.physicalSize = const Size(900, 760);
        await tester.pumpAndSettle();
        expect(
          tester.getCenter(find.byKey(const Key('unlock'))).dx,
          closeTo(450, 1),
        );
        expect(core.geometryCalls, isEmpty);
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

  testWidgets('read-only entry omits the edit action and still shows detail', (
    tester,
  ) async {
    final core = WebsiteCore()..readOnly = true;
    await prepare(tester, core);
    final edit = find.byKey(const Key('edit-entry-workspace'));
    expect(edit, findsNothing);
    expect(find.byKey(const Key('entry-more-actions')), findsOneWidget);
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
    expect(core.prepareArguments?['revision'], core.historyRevision);
    expect(core.launchArguments?['ticket'], 99);
    expect(core.prepareArguments?['id'], isNotEmpty);
    expect(core.launchArguments?['host'], 2);
    expect(core.launchArguments!.keys.toSet(), {
      'host',
      'handle',
      'epoch',
      'ticket',
    });
    for (final key in ['url', 'value', 'field']) {
      expect(core.launchArguments!.containsKey(key), isFalse);
    }
    expect(core.fieldReads, 0);
  });

  testWidgets(
    'website action refuses a revision not observed in the inspector',
    (tester) async {
      final core = WebsiteCore();
      await prepare(tester, core);
      final observed = core.historyRevision;
      core.historyRevision++;
      await tester.tap(find.byKey(const Key('open-entry-url')));
      await tester.pumpAndSettle();
      expect(core.prepareArguments?['revision'], observed);
      expect(core.launches, 0);
      expect(core.fieldReads, 0);
      expect(find.text('密码库已锁定或条目已改变，请重新打开条目'), findsOneWidget);
    },
  );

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

  testWidgets('late preparation after lock cannot call the platform launcher', (
    tester,
  ) async {
    final core = WebsiteCore()..pendingPrepare = Completer<Object?>();
    await prepare(tester, core);
    await tester.tap(find.byKey(const Key('open-entry-url')));
    await tester.pump();
    expect(core.preparations, 1);
    expect(core.launches, 0);
    await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .handlePlatformMessage(
          coreChannel.name,
          const StandardMethodCodec().encodeMethodCall(
            const MethodCall('locked'),
          ),
          (_) {},
        );
    await tester.pumpAndSettle();
    core.pendingPrepare!.complete(
      jsonEncode({'epoch': 1, 'revision': 0, 'launchToken': 99}),
    );
    await tester.pumpAndSettle();
    expect(core.launches, 0);
    expect(find.byKey(const Key('open-entry-url')), findsNothing);
  });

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
