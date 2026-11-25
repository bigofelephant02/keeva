import 'dart:async';

import 'package:keeplune/main.dart' show KeepluneApp, VaultWindow;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:keeplune/application/document_vaults.dart';
import 'package:keeplune/application/vault_open_flow.dart';
import 'package:keeplune/application/window_navigation.dart';
import 'package:keeplune/vault_creation_fields.dart'
    show VaultCreationSubmission;
import 'package:keeplune/application/window_session.dart';
import 'package:keeplune/bridge/vault_unlock.dart' show invalidVaultPassword;
import 'package:keeplune/platform/contracts.dart';
import 'package:keeplune/src/rust/api.dart' show BridgeWindowLockEvent;
import 'package:keeplune/platform/composition.dart';
import '../synthetic_linux_save_access.dart';

import '../synthetic_preference_storage.dart';

import '../synthetic_macos_host.dart' show SyntheticSecureInput;

class Entry extends ChangeNotifier implements VaultEntryUseCase, VaultOpening {
  @override
  VaultOpening get vaultOpenFlow => this;
  @override
  String? candidateFileFailure;
  @override
  List<RecentVaultLocation> recentVaults = const [];
  @override
  Set<String> unavailableRecentVaults = const {};
  @override
  Future<void> refreshRecent() async {}
  @override
  Future<void> removeRecent(String id) async {}
  @override
  Future<bool> requestRecent(String id) async => false;
  @override
  bool get opening => false;
  @override
  bool get selecting => false;
  @override
  bool get restoring => false;
  @override
  Future<void> restore({
    required Future<bool> Function() readPreference,
    required bool Function() active,
    required void Function() changed,
    required bool Function() canReopen,
  }) async {}
  @override
  bool busy = false;
  @override
  String? error;
  @override
  bool canReselect = false;
  String? name;
  late WindowSessionController window;
  bool unlocked = false;
  int creates = 0, locks = 0, unlocks = 0;
  bool rejectPassword = false;
  int creationCancellations = 0;

  @override
  void cancelCreation() => creationCancellations++;

  var creationOutcome = VaultCreationOutcome.opened;
  @override
  Future<VaultCreationSubmission?> create(
    String title,
    String password, {
    bool Function()? formIsCurrent,
  }) async {
    creates++;
    if (creationOutcome != VaultCreationOutcome.opened) {
      error = '请检查保存位置';
      return (outcome: creationOutcome, error: error);
    }
    name = title;
    window.clearSession(selection: (id: title, filename: title));
    notifyListeners();
    return (outcome: creationOutcome, error: null);
  }

  @override
  Future<bool> requestOpen() async {
    name = 'Synthetic.kdbx';
    error = null;
    canReselect = false;
    window.clearSession(selection: (id: name, filename: name));
    notifyListeners();
    return true;
  }

  @override
  Future<bool> unlock(String password) async {
    unlocks++;
    if (rejectPassword) {
      error = invalidVaultPassword;
      notifyListeners();
      return false;
    }
    unlocked = true;
    notifyListeners();
    return true;
  }

  @override
  PlatformException? retire({bool retainSelection = true}) {
    locks++;
    busy = false;
    unlocked = false;
    notifyListeners();
    return null;
  }
}

Widget entryApp(Entry entry, {PlatformServices? services}) => ProviderScope(
  overrides: [
    windowNavigationProvider.overrideWith(WindowNavigationController.new),
    windowSessionProvider.overrideWith(
      (_) =>
          WindowSessionController()
            ..clearSession(selection: (id: entry.name, filename: entry.name)),
    ),
    documentVaultFactoryProvider.overrideWithValue((window, _, _, _) {
      entry.window = window;
      return entry;
    }),
    platformServicesProvider.overrideWithValue(
      services ?? PlatformServices(secureInput: const SyntheticSecureInput()),
    ),
  ],
  child: const KeepluneApp(home: VaultWindow()),
);

void main() {
  testWidgets(
    'expired access shows a toast and keeps the file selection command',
    (tester) async {
      final entry = Entry()..name = 'Unavailable.kdbx';
      await tester.pumpWidget(entryApp(entry));
      await tester.pumpAndSettle();
      final unlock = find.byKey(const Key('unlock'));
      final initialPosition = tester.getTopLeft(unlock);
      entry
        ..error = '文件访问已失效，请重新选择密码库。'
        ..canReselect = true
        ..notifyListeners();
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('entry-feedback')), findsNothing);
      expect(find.text(entry.error!), findsOneWidget);
      final position = tester.getTopLeft(unlock);
      expect(position.dx, initialPosition.dx);
      expect(position.dy, closeTo(initialPosition.dy, 2));
      await tester.tap(unlock);
      expect(entry.unlocks, 0);
      await tester.tap(find.text('重新选择'));
      await tester.pumpAndSettle();

      expect(entry.name, 'Synthetic.kdbx');
      expect(entry.unlocked, isFalse);
    },
  );

  testWidgets(
    'failed unlock clears the submitted password and marks its field',
    (tester) async {
      final entry = Entry()
        ..name = 'Synthetic.kdbx'
        ..rejectPassword = true;
      await tester.pumpWidget(entryApp(entry));
      await tester.pumpAndSettle();
      final field = find.byType(EditableText);
      await tester.tap(find.byKey(const Key('unlock')));
      await tester.pumpAndSettle();
      expect(find.text('请输入主密码'), findsOneWidget);
      expect(entry.unlocks, 0);

      await tester.enterText(field, 'synthetic-wrong-password');
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pumpAndSettle();

      expect(entry.unlocks, 1);
      expect(tester.widget<EditableText>(field).controller.text, isEmpty);
      expect(find.text(invalidVaultPassword), findsOneWidget);
      expect(entry.unlocked, isFalse);

      await tester.enterText(field, 'synthetic-retry');
      await tester.pumpAndSettle();
      expect(find.text(invalidVaultPassword), findsNothing);
    },
  );

  testWidgets('locked vault opens settings through the shared shortcut', (
    tester,
  ) async {
    const channel = MethodChannel('test/preferences');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (_) async => '{}');
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final entry = Entry()..name = 'Synthetic.kdbx';
    final services = PlatformServices(
      secureInput: const SyntheticSecureInput(),
      preferences: const SyntheticPreferenceStorage(channel),
      documentEditingSaveAccess: SyntheticLinuxSaveAccess.new,
    );
    await tester.pumpWidget(entryApp(entry, services: services));
    await tester.pumpAndSettle();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.comma);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();

    expect(find.byType(AlertDialog), findsOneWidget);
    expect(find.text('恢复上次浏览位置'), findsOneWidget);
    expect(find.byKey(const Key('backup-enabled')), findsOneWidget);
    expect(find.byKey(const Key('settings-manual-backup')), findsNothing);
    expect(entry.unlocked, isFalse);
    expect(entry.name, 'Synthetic.kdbx');
  });

  testWidgets('the standard lock shortcut cancels a pending document unlock', (
    tester,
  ) async {
    final entry = Entry()
      ..name = 'Synthetic.kdbx'
      ..busy = true;
    await tester.pumpWidget(entryApp(entry));
    await tester.pump();

    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyL);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();

    expect(entry.locks, 1);
    expect(entry.busy, isFalse);
    expect(entry.unlocked, isFalse);
    expect(entry.name, 'Synthetic.kdbx');
  });

  testWidgets('locked vault uses the shared open keyboard command', (
    tester,
  ) async {
    final entry = Entry();
    await tester.pumpWidget(entryApp(entry));
    await tester.pumpAndSettle();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyO);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();

    expect(entry.name, 'Synthetic.kdbx');
    expect(find.byKey(const Key('password')), findsOneWidget);
  });

  testWidgets(
    'system lock revokes file work while picker backgrounding does not',
    (tester) async {
      final locks = StreamController<BridgeWindowLockEvent>();
      addTearDown(locks.close);
      final entry = Entry()..busy = true;
      await tester.pumpWidget(
        entryApp(
          entry,
          services: PlatformServices(
            secureInput: const SyntheticSecureInput(),
            systemLockEvents: locks.stream,
          ),
        ),
      );
      await tester.pump();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
      await tester.pump();
      expect(entry.locks, 0);
      expect(entry.busy, isTrue);

      locks.add(BridgeWindowLockEvent.systemLock);
      await tester.pump();
      expect(entry.locks, 1);
      expect(entry.busy, isFalse);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    },
  );

  testWidgets('losing the system lock stream revokes the active document', (
    tester,
  ) async {
    final locks = StreamController<BridgeWindowLockEvent>();
    addTearDown(locks.close);
    final entry = Entry()..busy = true;
    await tester.pumpWidget(
      entryApp(
        entry,
        services: PlatformServices(
          secureInput: const SyntheticSecureInput(),
          systemLockEvents: locks.stream,
        ),
      ),
    );
    await tester.pump();

    locks.addError(PlatformException(code: 'session_lock_unavailable'));
    await tester.pump();
    expect(entry.locks, 1);
    expect(entry.busy, isFalse);
  });

  testWidgets('system lock closes an unfinished creation dialog', (
    tester,
  ) async {
    final locks = StreamController<BridgeWindowLockEvent>();
    addTearDown(locks.close);
    final entry = Entry();
    await tester.pumpWidget(
      entryApp(
        entry,
        services: PlatformServices(
          secureInput: const SyntheticSecureInput(),
          systemLockEvents: locks.stream,
        ),
      ),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('新建密码库'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('vault-password')),
      'synthetic-only',
    );
    locks.add(BridgeWindowLockEvent.systemLock);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('vault-password')), findsNothing);
    expect(entry.creates, 0);
    expect(entry.locks, 1);
  });

  testWidgets('retrying the selected creation target freezes the form', (
    tester,
  ) async {
    final entry = Entry()
      ..creationOutcome = VaultCreationOutcome.retrySameDestination;
    await tester.pumpWidget(entryApp(entry));
    await tester.pumpAndSettle();
    await tester.tap(find.text('新建密码库'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('vault-password')),
      'synthetic-only',
    );
    await tester.enterText(
      find.byKey(const Key('vault-confirmation')),
      'synthetic-only',
    );
    final create = find.byKey(const Key('create-vault'));
    await tester.tap(create);
    await tester.pumpAndSettle();
    expect(find.text('重试'), findsOneWidget);
    expect(
      tester.widget<TextField>(find.byKey(const Key('vault-password'))).enabled,
      isFalse,
    );
    await tester.tap(create);
    await tester.pumpAndSettle();
    expect(entry.creates, 2);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(entry.creationCancellations, 1);
  });

  testWidgets('uncertain creation closes without offering another creation', (
    tester,
  ) async {
    final entry = Entry()
      ..creationOutcome = VaultCreationOutcome.checkDestination;
    await tester.pumpWidget(entryApp(entry));
    await tester.pumpAndSettle();
    await tester.tap(find.text('新建密码库'));
    await tester.pumpAndSettle();
    await tester.enterText(
      find.byKey(const Key('vault-password')),
      'synthetic-only',
    );
    await tester.enterText(
      find.byKey(const Key('vault-confirmation')),
      'synthetic-only',
    );
    await tester.tap(find.byKey(const Key('create-vault')));
    await tester.pumpAndSettle();
    expect(find.text('请检查保存位置'), findsOneWidget);
    expect(find.byKey(const Key('create-vault')), findsNothing);
    expect(
      tester
          .widget<TextField>(find.byKey(const Key('vault-password')))
          .controller!
          .text,
      isEmpty,
    );
    expect(entry.creates, 1);
  });

  testWidgets('compact creation validates confirmation and returns to unlock', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final entry = Entry();
    await tester.pumpWidget(entryApp(entry));
    await tester.pumpAndSettle();
    await tester.tap(find.text('新建密码库'));
    await tester.pumpAndSettle();
    final inputs = find.byType(TextField);
    await tester.enterText(inputs.at(1), 'synthetic-only');
    await tester.enterText(inputs.at(2), 'different');
    await tester.ensureVisible(find.text('创建'));
    await tester.tap(find.text('创建'));
    await tester.pump();
    expect(entry.creates, 0);
    expect(find.text('两次输入的密码不一致'), findsOneWidget);
    await tester.enterText(inputs.at(2), 'synthetic-only');
    await tester.ensureVisible(find.text('创建'));
    await tester.tap(find.text('创建'));
    await tester.pumpAndSettle();
    expect(entry.creates, 1);
    expect(find.byKey(const Key('unlock')), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
