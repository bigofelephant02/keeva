import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keeplune_ui/keeplune_ui.dart' show KButton;

import 'editing_test.dart' show SyntheticCore, prepare;
import 'synthetic_macos_host.dart';

class QuickCore extends SyntheticCore {
  bool configured = false, capable = true;
  bool lostEnableReply = false, forgedEnableReply = false;
  String? quickFailure, enableFailure;
  Completer<Object?>? enableCompletion, contextCompletion;
  int quickAuthentications = 0, enables = 0, disables = 0;
  final canceledOperations = <int>[];
  int? activeOperation;
  String? activePresentation;
  final closedPresentations = <String>{};

  void closeSettings(String presentation) {
    closedPresentations.add(presentation);
    final operation = activeOperation;
    if (activePresentation == presentation && operation != null) {
      canceledOperations.add(operation);
    }
  }

  Map<String, dynamic> state(bool unlocked) => {
    'enabled': configured,
    'canEnable': unlocked && !configured,
    'canDisable': unlocked && configured,
    'canAuthenticate': !unlocked && configured,
  };
  @override
  Future<Object?> handle(MethodCall call) async {
    final args = call.arguments is Map ? call.arguments as Map : const {};
    switch (call.method) {
      case 'quickUnlockContext':
        await contextCompletion?.future;
        return {
          'host': 2,
          'source': 1,
          'selection': expectedSource,
          'available': capable,
        };
      case 'syntheticQueryQuickUnlock':
        return state(args['handle'] != null);
      case 'syntheticEnableQuickUnlock':
        final presentation = args['presentation'] as String?;
        if (closedPresentations.contains(presentation)) {
          throw PlatformException(code: 'cancelled');
        }
        enables++;
        activePresentation = presentation;
        final operation = args['operation'] as int;
        activeOperation = operation;
        await enableCompletion?.future;
        if (canceledOperations.contains(operation))
          throw PlatformException(code: 'cancelled');
        if (enableFailure != null)
          throw PlatformException(code: enableFailure!);
        if (forgedEnableReply) return {...state(true), 'enabled': true};
        configured = true;
        if (lostEnableReply) throw PlatformException(code: 'uncertain');
        return state(true);
      case 'syntheticDisableQuickUnlock':
        disables++;
        configured = false;
        return state(true);
      case 'syntheticCancelQuickUnlock':
        canceledOperations.add(args['operation'] as int);
        return <String, dynamic>{};
      case 'syntheticQuickUnlock':
        quickAuthentications++;
        expectSync(args.containsKey('password'), isFalse);
        expectSync(args['unlockAttempt'], greaterThan(0));
        if (quickFailure != null) throw PlatformException(code: quickFailure!);
        return {
          'host': 2,
          'handle': 1,
          'epoch': 1,
          'editable': !readOnly,
          'vaultName': 'Synthetic Vault',
        };
    }
    return super.handle(call);
  }
}

Future<void> event(WidgetTester tester, String method, [Object? args]) async {
  if (method == 'quickUnlockRequested' && args is String)
    args = {'action': args, 'presentation': 'settings-a'};
  unawaited(
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .handlePlatformMessage(
          coreChannel.name,
          const StandardMethodCodec().encodeMethodCall(
            MethodCall(method, args),
          ),
          (_) {},
        ),
  );
  await tester.pumpAndSettle();
}

Future<void> locked(WidgetTester tester, QuickCore core) async {
  await prepare(tester, core);
  await tester.tap(find.byKey(const Key('lock')));
  await tester.pumpAndSettle();
}

void main() {
  for (final configured in [false, true]) {
    for (final capable in [false, true]) {
      testWidgets(
        'Biometric unlock is conditional and primary password remains available: $configured/$capable',
        (tester) async {
          final core = QuickCore()
            ..configured = configured
            ..capable = capable;
          await locked(tester, core);
          expect(
            find.byKey(const Key('quick-unlock')).hitTestable(),
            configured && capable ? findsOneWidget : findsNothing,
          );
          expect(find.byKey(const Key('password')), findsOneWidget);
          expect(find.byKey(const Key('unlock')), findsOneWidget);
          expect(core.quickAuthentications, 0);
          await tester.pumpWidget(const SizedBox.shrink());
        },
      );
    }
  }
  testWidgets(
    'quick authentication preserves read-only access without creating a writer',
    (tester) async {
      final core = QuickCore()
        ..configured = true
        ..readOnly = true;
      await locked(tester, core);
      await tester.tap(find.byKey(const Key('quick-unlock')).hitTestable());
      await tester.pumpAndSettle();
      expect(core.quickAuthentications, 1);
      expect(core.unlockWriterAdmissions, 0);
      expect(find.text('Synthetic title'), findsWidgets);
      expect(find.byKey(const Key('new-entry')), findsNothing);
      expect(find.byKey(const Key('save')), findsNothing);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
  testWidgets(
    'pending submitted recovery keeps the primary path instead of quick-unlocking the old file',
    (tester) async {
      final core = QuickCore()..configured = true;
      await prepare(tester, core);
      core.recoveryDisposition = 1;
      await tester.tap(find.byKey(const Key('lock')));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('quick-unlock')).hitTestable(), findsNothing);
      expect(find.byKey(const Key('password')), findsOneWidget);
      expect(core.quickAuthentications, 0);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
  testWidgets(
    'already-saved recovery cleanup is automatic before quick auth without primary KDF',
    (tester) async {
      final core = QuickCore()..configured = true;
      await prepare(tester, core);
      final primary = core.ordinaryUnlocks;
      core.recoveryDisposition = 2;
      await tester.tap(find.byKey(const Key('lock')));
      await tester.pumpAndSettle();
      expect(
        find.byKey(const Key('quick-unlock')).hitTestable(),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const Key('quick-unlock')).hitTestable());
      await tester.pumpAndSettle();
      expect(core.savedCleanupCalls, 1);
      expect(core.quickAuthentications, 1);
      expect(core.ordinaryUnlocks, primary);
      expect(find.text('Synthetic title'), findsWidgets);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
  for (final failure in [null, 'cancelled', 'authenticationFailed']) {
    testWidgets(
      'one biometric unlock action uses ordinary attempt lifecycle and falls back to primary: $failure',
      (tester) async {
        final core = QuickCore()
          ..configured = true
          ..quickFailure = failure;
        await locked(tester, core);
        final primaryUnlocks = core.ordinaryUnlocks;
        await tester.enterText(
          find.byKey(const Key('password')),
          'Unsubmitted primary input',
        );
        await tester.tap(find.byKey(const Key('quick-unlock')).hitTestable());
        await tester.pumpAndSettle();
        expect(core.quickAuthentications, 1);
        expect(core.ordinaryUnlocks, primaryUnlocks);
        if (failure == null) {
          expect(find.text('Synthetic title'), findsWidgets);
          expect(find.byKey(const Key('password')), findsNothing);
        } else {
          expect(find.byKey(const Key('password')), findsOneWidget);
          expect(
            tester
                .widget<TextField>(find.byKey(const Key('password')))
                .controller!
                .text,
            'Unsubmitted primary input',
          );
          expect(
            find.text('暂时无法使用生物识别，请使用主密码解锁。'),
            failure == 'cancelled' ? findsNothing : findsOneWidget,
          );
        }
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }
  for (final failure in [null, 'cancelled', 'unavailable']) {
    testWidgets(
      'one enable intent completes or returns one actionable state: $failure',
      (tester) async {
        final core = QuickCore()..enableFailure = failure;
        await prepare(tester, core);
        await event(tester, 'quickUnlockRequested', 'enable');
        expect(core.enables, 1);
        expect(core.configured, failure == null);
        final state = core.reportedInterface!['quickUnlock'] as Map;
        expect(state['configured'], failure == null);
        expect(state['working'], false);
        expect(state['error'], failure == 'unavailable' ? isNotNull : isNull);
        if (failure == null) {
          await event(tester, 'quickUnlockRequested', 'disable');
          expect(core.disables, 1);
          expect(core.configured, isFalse);
        }
        await tester.pumpWidget(const SizedBox.shrink());
      },
    );
  }
  testWidgets(
    'successful enable DTO alone does not substitute for confirmed configuration',
    (tester) async {
      final core = QuickCore()..forgedEnableReply = true;
      await prepare(tester, core);
      await event(tester, 'quickUnlockRequested', 'enable');
      expect(core.enables, 1);
      expect(core.configured, isFalse);
      final state = core.reportedInterface!['quickUnlock'] as Map;
      expect(state['configured'], false);
      expect(state['working'], isFalse);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
  testWidgets(
    'lost enable ACK is automatically verified without a second enrollment',
    (tester) async {
      final core = QuickCore()..lostEnableReply = true;
      await prepare(tester, core);
      await event(tester, 'quickUnlockRequested', 'enable');
      expect(core.enables, 1);
      expect(core.configured, isTrue);
      final state = core.reportedInterface!['quickUnlock'] as Map;
      expect(state['configured'], true);
      expect(state['error'], isNull);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
  testWidgets(
    'closing settings cancels exact operation and ignores its late result',
    (tester) async {
      final core = QuickCore()..enableCompletion = Completer<Object?>();
      await prepare(tester, core);
      await event(tester, 'quickUnlockRequested', 'enable');
      final operation = core.activeOperation;
      expect(operation, isNotNull);
      core.closeSettings('settings-a');
      expect(core.canceledOperations, [operation]);
      core.enableCompletion!.complete(null);
      await tester.pumpAndSettle();
      expect(core.configured, isFalse);
      expect(core.enables, 1);
      expect(
        (core.reportedInterface!['quickUnlock'] as Map)['configured'],
        false,
      );
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
  testWidgets(
    'late canceled settings intent does not replace a newer successful configuration',
    (tester) async {
      final old = Completer<Object?>();
      final core = QuickCore()..enableCompletion = old;
      await prepare(tester, core);
      await event(tester, 'quickUnlockRequested', 'enable');
      final original = core.activeOperation;
      core.closeSettings('settings-a');
      old.complete(null);
      await tester.pumpAndSettle();
      core.enableCompletion = null;
      await event(tester, 'quickUnlockRequested', {
        'action': 'enable',
        'presentation': 'settings-b',
      });
      expect(core.enables, 2);
      expect(core.activeOperation, isNot(original));
      await tester.pumpAndSettle();
      expect(core.configured, isTrue);
      expect(core.canceledOperations, [original]);
      expect(
        (core.reportedInterface!['quickUnlock'] as Map)['configured'],
        true,
      );
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
  testWidgets(
    'late close from an older settings presentation cannot cancel a newer operation',
    (tester) async {
      final core = QuickCore()..enableCompletion = Completer<Object?>();
      await prepare(tester, core);
      await event(tester, 'quickUnlockRequested', {
        'action': 'enable',
        'presentation': 'settings-b',
      });
      final operation = core.activeOperation;
      core.closeSettings('settings-a');
      expect(core.canceledOperations, isEmpty);
      expect((core.reportedInterface!['quickUnlock'] as Map)['working'], true);
      core.closeSettings('settings-b');
      expect(core.canceledOperations, [operation]);
      core.enableCompletion!.complete(null);
      await tester.pumpAndSettle();
      expect(core.configured, false);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
  testWidgets(
    'closing the matching settings presentation before the worker starts prevents enrollment',
    (tester) async {
      final core = QuickCore();
      await prepare(tester, core);
      core.contextCompletion = Completer<Object?>();
      await event(tester, 'quickUnlockRequested', 'enable');
      core.closeSettings('settings-a');
      core.contextCompletion!.complete(null);
      await tester.pumpAndSettle();
      expect(core.enables, 0);
      expect(core.canceledOperations, isEmpty);
      expect(core.configured, false);
      expect((core.reportedInterface!['quickUnlock'] as Map)['working'], false);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
  testWidgets(
    'window close cancels temporary enrollment before completing the existing close contract',
    (tester) async {
      final core = QuickCore()..enableCompletion = Completer<Object?>();
      await prepare(tester, core);
      await event(tester, 'quickUnlockRequested', 'enable');
      final operation = core.activeOperation;
      Object? reply;
      unawaited(
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .handlePlatformMessage(
              coreChannel.name,
              const StandardMethodCodec().encodeMethodCall(
                MethodCall('requestClose', {
                  for (final key in ['selection', 'handle', 'epoch'])
                    key: core.reportedInterface?[key],
                  'conflictExit': false,
                }),
              ),
              (data) {
                if (data != null)
                  reply = const StandardMethodCodec().decodeEnvelope(data);
              },
            ),
      );
      await tester.pumpAndSettle();
      expect(reply, true);
      expect(core.canceledOperations, [operation]);
      expect(core.saves, 0);
      core.enableCompletion!.complete(null);
      await tester.pumpAndSettle();
      expect(core.configured, false);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
  testWidgets(
    'returning to the app refreshes platform capability without starting authentication',
    (tester) async {
      final core = QuickCore()..configured = true;
      await locked(tester, core);
      expect(
        find.byKey(const Key('quick-unlock')).hitTestable(),
        findsOneWidget,
      );
      core.capable = false;
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('quick-unlock')).hitTestable(), findsNothing);
      expect(find.byKey(const Key('password')), findsOneWidget);
      expect(core.quickAuthentications, 0);
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
  testWidgets(
    'configured current vault can opt out even when platform capability is unavailable',
    (tester) async {
      final core = QuickCore()
        ..configured = true
        ..capable = false;
      await prepare(tester, core);
      await event(tester, 'quickUnlockRequested', 'disable');
      expect(core.disables, 1);
      expect(core.configured, false);
      expect(core.quickAuthentications, 0);
      expect(
        (core.reportedInterface!['quickUnlock'] as Map)['configured'],
        false,
      );
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
  testWidgets(
    'delayed quick capability preserves primary geometry and focus with no hidden accessibility or tab stop',
    (tester) async {
      final core = QuickCore()..configured = true;
      await prepare(tester, core);
      core.contextCompletion = Completer<Object?>();
      await tester.tap(find.byKey(const Key('lock')));
      await tester.pumpAndSettle();
      final semantics = tester.ensureSemantics();
      final password = find.byKey(const Key('password'));
      final unlock = find.byKey(const Key('unlock'));
      final rawQuick = find.byKey(const Key('quick-unlock'));
      final passwordRect = tester.getRect(password),
          unlockRect = tester.getRect(unlock);
      expect(rawQuick.hitTestable(), findsNothing);
      expect(find.semantics.byLabel('使用生物识别'), findsNothing);
      expect(tester.widget<KButton>(rawQuick).onPressed, isNull);
      for (var index = 0; index < 4; index++) {
        await tester.sendKeyEvent(LogicalKeyboardKey.tab);
        await tester.pumpAndSettle();
        var quickFocused = false;
        FocusManager.instance.primaryFocus?.context?.visitAncestorElements((
          element,
        ) {
          quickFocused = element.widget.key == const Key('quick-unlock');
          return !quickFocused;
        });
        expect(quickFocused, isFalse);
      }
      await tester.tap(password);
      await tester.pumpAndSettle();
      final focus = FocusManager.instance.primaryFocus;
      core.contextCompletion!.complete(null);
      await tester.pumpAndSettle();
      expect(rawQuick.hitTestable(), findsOneWidget);
      expect(tester.getRect(password), passwordRect);
      expect(tester.getRect(unlock), unlockRect);
      expect(FocusManager.instance.primaryFocus, same(focus));
      expect(tester.getTopLeft(rawQuick).dy, greaterThan(unlockRect.bottom));
      expect(find.semantics.byLabel('使用生物识别'), findsOneWidget);
      core.capable = false;
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(rawQuick.hitTestable(), findsNothing);
      expect(find.semantics.byLabel('使用生物识别'), findsNothing);
      expect(tester.getRect(password), passwordRect);
      expect(tester.getRect(unlock), unlockRect);
      expect(FocusManager.instance.primaryFocus, same(focus));
      semantics.dispose();
      await tester.pumpWidget(const SizedBox.shrink());
    },
  );
}
