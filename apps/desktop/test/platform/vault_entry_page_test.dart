import 'dart:async';

import 'package:keeplune/main.dart' show KeepluneApp, buildVaultWindow;

import 'package:keeplune/application/vault_workspace_access.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:keeplune/application/document_vaults.dart';
import 'package:keeplune/application/vault_entry_page.dart';
import 'package:keeplune/bridge/vault_unlock.dart' show invalidVaultPassword;
import 'package:keeplune/platform/contracts.dart';
import 'package:keeplune/platform/directory_entry_metadata.dart';
import 'package:keeplune/platform/composition.dart';
import 'package:keeplune/platform/linux_documents.dart';
import 'package:keeplune/platform/preference_storage.dart';

class Entry extends ChangeNotifier implements VaultEntryUseCase {
  @override bool get restoring => false;
  @override VaultWorkspaceAccess? get workspace => null;
  @override
  Future<void> restoreStartup() async {}
  @override
  bool busy = false;
  @override
  String? error;
  @override
  bool canReselect = false;
  @override
  String? name;
  @override
  String? get vaultTitle => null;
  @override
  String? get selectedSource => name;
  @override
  bool unlocked = false;
  int creates = 0, locks = 0, unlocks = 0;
  bool rejectPassword = false;
  int creationCancellations = 0;

  @override
  void cancelCreation() => creationCancellations++;

  var creationOutcome = VaultCreationOutcome.opened;
  @override
  Future<VaultCreationOutcome> create(String title, String password) async {
    creates++;
    if (creationOutcome != VaultCreationOutcome.opened) {
      error = '请检查保存位置';
      return creationOutcome;
    }
    name = title;
    notifyListeners();
    return creationOutcome;
  }

  @override
  Future<bool> open() async {
    name = 'Synthetic.kdbx';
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
  Future<void> close({bool finishSubmittedChanges = false}) async {
    name = null;
    notifyListeners();
  }

  @override
  void lock() {
    locks++;
    busy = false;
    unlocked = false;
    notifyListeners();
  }
}

void main() {
  testWidgets('expired recent access offers the shared file selection command', (tester) async {
    final entry = Entry()
      ..error = '文件访问已失效，请重新选择密码库。'
      ..canReselect = true;
    await tester.pumpWidget(KeepluneApp(
      home: VaultEntryPage(
        buildWindow: buildVaultWindow,
        createUseCase: () => entry,
      ),
    ));
    await tester.pumpAndSettle();

    await tester.tap(find.text('重新选择'));
    await tester.pumpAndSettle();

    expect(entry.name, 'Synthetic.kdbx');
    expect(entry.unlocked, isFalse);
  });

  testWidgets('failed unlock clears the submitted password and marks its field', (
    tester,
  ) async {
    final entry = Entry()
      ..name = 'Synthetic.kdbx'
      ..rejectPassword = true;
    await tester.pumpWidget(KeepluneApp(
      home: VaultEntryPage(
        buildWindow: buildVaultWindow,
        createUseCase: () => entry,
      ),
    ));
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
  });

  testWidgets('locked vault opens settings through the shared shortcut', (
    tester,
  ) async {
    const channel = MethodChannel('test/preferences');
    final messenger = TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(channel, (_) async => <String, dynamic>{});
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    final entry = Entry()..name = 'Synthetic.kdbx';
    final services = PlatformServices(
      capabilities: {},
      locations: UnsupportedLocations(),
      runtime: UnsupportedRuntime(),
      preferences: const ChannelPreferenceStorage(channel),
      documentEntryMetadata: DirectoryEntryMetadataAccess(() async => '/synthetic/metadata'),
      documentEditingSaveAccess: LinuxDocumentSafeWriteAccess.new,
    );
    await tester.pumpWidget(ProviderScope(
      overrides: [platformServicesProvider.overrideWithValue(services)],
      child: KeepluneApp(home: VaultEntryPage(
        buildWindow: buildVaultWindow,
        createUseCase: () => entry,
      )),
    ));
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
    await tester.pumpWidget(KeepluneApp(
      home: VaultEntryPage(
        buildWindow: buildVaultWindow,
        createUseCase: () => entry,
      ),
    ));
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

  testWidgets('locked vault uses the shared open keyboard command', (tester) async {
    final entry = Entry();
    await tester.pumpWidget(KeepluneApp(
      home: VaultEntryPage(
        buildWindow: buildVaultWindow,
        createUseCase: () => entry,
      ),
    ));
    await tester.pumpAndSettle();
    await tester.sendKeyDownEvent(LogicalKeyboardKey.controlLeft);
    await tester.sendKeyEvent(LogicalKeyboardKey.keyO);
    await tester.sendKeyUpEvent(LogicalKeyboardKey.controlLeft);
    await tester.pumpAndSettle();

    expect(entry.name, 'Synthetic.kdbx');
    expect(find.byKey(const Key('password')), findsOneWidget);
  });

  testWidgets('system lock revokes file work while picker backgrounding does not', (
    tester,
  ) async {
    final locks = StreamController<Object?>();
    addTearDown(locks.close);
    final entry = Entry()..busy = true;
    await tester.pumpWidget(ProviderScope(
      overrides: [
        platformServicesProvider.overrideWithValue(PlatformServices(
          capabilities: {},
          locations: UnsupportedLocations(),
          runtime: UnsupportedRuntime(),
          systemLockEvents: locks.stream,
        )),
      ],
      child: KeepluneApp(home: VaultEntryPage(
        buildWindow: buildVaultWindow,
        createUseCase: () => entry,
      )),
    ));
    await tester.pump();
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.hidden);
    await tester.pump();
    expect(entry.locks, 0);
    expect(entry.busy, isTrue);

    locks.add(null);
    await tester.pump();
    expect(entry.locks, 1);
    expect(entry.busy, isFalse);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
  });

  testWidgets('losing the system lock stream revokes the active document', (tester) async {
    final locks = StreamController<Object?>();
    addTearDown(locks.close);
    final entry = Entry()..busy = true;
    await tester.pumpWidget(ProviderScope(
      overrides: [
        platformServicesProvider.overrideWithValue(PlatformServices(
          capabilities: {},
          locations: UnsupportedLocations(),
          runtime: UnsupportedRuntime(),
          systemLockEvents: locks.stream,
        )),
      ],
      child: KeepluneApp(home: VaultEntryPage(
        buildWindow: buildVaultWindow,
        createUseCase: () => entry,
      )),
    ));
    await tester.pump();

    locks.addError(PlatformException(code: 'session_lock_unavailable'));
    await tester.pump();
    expect(entry.locks, 1);
    expect(entry.busy, isFalse);
  });

  testWidgets('system lock closes an unfinished creation dialog', (tester) async {
    final locks = StreamController<Object?>();
    addTearDown(locks.close);
    final entry = Entry();
    await tester.pumpWidget(ProviderScope(
      overrides: [
        platformServicesProvider.overrideWithValue(PlatformServices(
          capabilities: {},
          locations: UnsupportedLocations(),
          runtime: UnsupportedRuntime(),
          systemLockEvents: locks.stream,
        )),
      ],
      child: KeepluneApp(home: VaultEntryPage(
        buildWindow: buildVaultWindow,
        createUseCase: () => entry,
      )),
    ));
    await tester.pumpAndSettle();
    await tester.tap(find.text('新建密码库'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('vault-password')), 'synthetic-only');
    locks.add(null);
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('vault-password')), findsNothing);
    expect(entry.creates, 0);
    expect(entry.locks, 1);
  });

  testWidgets('retrying the selected creation target freezes the form', (tester) async {
    final entry = Entry()..creationOutcome = VaultCreationOutcome.retrySameDestination;
    await tester.pumpWidget(KeepluneApp(home: VaultEntryPage(
        buildWindow: buildVaultWindow,
        createUseCase: () => entry,
      )));
    await tester.pumpAndSettle();
    await tester.tap(find.text('新建密码库'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('vault-password')), 'synthetic-only');
    await tester.enterText(find.byKey(const Key('vault-confirmation')), 'synthetic-only');
    final create = find.byKey(const Key('create-vault'));
    await tester.tap(create);
    await tester.pumpAndSettle();
    expect(find.text('重试'), findsOneWidget);
    expect(tester.widget<TextField>(find.byKey(const Key('vault-password'))).enabled, isFalse);
    await tester.tap(create);
    await tester.pumpAndSettle();
    expect(entry.creates, 2);
    await tester.tap(find.text('取消'));
    await tester.pumpAndSettle();
    expect(entry.creationCancellations, 1);
  });

  testWidgets('uncertain creation closes without offering another creation', (tester) async {
    final entry = Entry()..creationOutcome = VaultCreationOutcome.checkDestination;
    await tester.pumpWidget(KeepluneApp(home: VaultEntryPage(
        buildWindow: buildVaultWindow,
        createUseCase: () => entry,
      )));
    await tester.pumpAndSettle();
    await tester.tap(find.text('新建密码库'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const Key('vault-password')), 'synthetic-only');
    await tester.enterText(find.byKey(const Key('vault-confirmation')), 'synthetic-only');
    await tester.tap(find.byKey(const Key('create-vault')));
    await tester.pumpAndSettle();
    expect(find.text('请检查保存位置'), findsOneWidget);
    expect(find.byKey(const Key('create-vault')), findsNothing);
    expect(
      tester.widget<TextField>(find.byKey(const Key('vault-password'))).controller!.text,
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
    await tester.pumpWidget(
      KeepluneApp(home: VaultEntryPage(
        buildWindow: buildVaultWindow,
        createUseCase: () => entry,
      )),
    );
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
