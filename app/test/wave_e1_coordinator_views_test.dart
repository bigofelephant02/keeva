import 'package:flutter_test/flutter_test.dart';
import 'package:keeva/pages/app_shell_coordinator.dart';
import 'package:keeva/pages/password_generator_views.dart';
import 'package:keeva/pages/shared/totp_preview_card.dart';
import 'package:keeva/pages/shared/workspace_menu_port.dart';
import 'package:keeva/pages/web_totp_bind_views.dart';
import 'package:keeva/src/rust/api/access.dart';
import 'package:keeva/src/rust/api/autofill.dart';
import 'package:keeva/src/rust/api/generator.dart';
import 'package:keeva/src/rust/api/remote.dart';
import 'package:keeva/src/rust/api/session_views.dart';
import 'package:keeva/theme/theme.dart';
import 'package:material_ui/material_ui.dart';

class _StubWorkspacePort implements WorkspaceMenuPort {
  @override
  String? get activeGroupId => 'group-1';
  @override
  String? get activeSession => 'session-1';
  @override
  bool get hasUnsubmittedInput => false;
  @override
  bool get isInRecycle => false;
  @override
  bool get isMenuBusy => false;
  @override
  bool get isMenuModal => false;
  @override
  String? get selectedEntryId => 'entry-1';
  @override
  bool get suppressesCopyToast => false;

  @override
  void beginNewEntry() {}
  @override
  void editSelectedEntry() {}
  @override
  void findInEntries() {}
  @override
  void recycleSelectedEntry() {}
  @override
  void runEditHistory({required bool redo}) {}
  @override
  Future<void> saveActiveDraft() async {}
  @override
  void toggleSidebar() {}
}

void main() {
  group('AppShellCoordinator Wave E1', () {
    test('setSettingsOpen gates buildMenuContext.modal without settingsOpen getter', () {
      final coordinator = AppShellCoordinator(
        readAccess: () => const AccessView(
          phase: AccessPhase.welcome,
          recent: [],
          actions: [],
          autoQuickUnlockReady: false,
        ),
        readConnections: () => const <ConnectionSummaryView>[],
      );
      addTearDown(coordinator.dispose);

      final port = _StubWorkspacePort();
      expect(
        coordinator.buildMenuContext(port, isComposing: false).modal,
        isFalse,
      );

      coordinator.setSettingsOpen(true);
      expect(
        coordinator.buildMenuContext(port, isComposing: false).modal,
        isTrue,
      );

      coordinator.setSettingsOpen(false);
      expect(
        coordinator.buildMenuContext(port, isComposing: false).modal,
        isFalse,
      );
    });

    test(
      'stale CreateFailed event after cancelCreate does not set createError',
      () {
        final coordinator = AppShellCoordinator(
          readAccess: () => const AccessView(
            phase: AccessPhase.welcome,
            recent: [],
            actions: [],
            autoQuickUnlockReady: false,
          ),
          readConnections: () => const <ConnectionSummaryView>[],
        );
        addTearDown(coordinator.dispose);

        coordinator.openCreate();
        coordinator.beginCreating();
        coordinator.cancelCreate();
        coordinator.handleCreateFailedEvent(OpenErrorView.io, null);

        expect(coordinator.creating, isFalse);
        expect(coordinator.creatingBusy, isFalse);
        expect(coordinator.createError, isNull);
      },
    );
  });

  group('WebTotp views & shared TotpCountdownController', () {
    testWidgets('WebTotpCountdownPreview ticks with TotpCountdownController', (
      t,
    ) async {
      var nowMs = 10_000;
      var expired = 0;
      final countdown = TotpCountdownController(
        now: () => DateTime.fromMillisecondsSinceEpoch(nowMs),
        onExpired: () => expired++,
      );
      addTearDown(countdown.dispose);

      const view = WebTotpBindView(
        bindId: 'bind-1',
        requestId: 'req-1',
        session: 'sess-1',
        pageUrl: 'https://example.invalid/totp',
        topOrigin: 'https://example.invalid',
        frameOrigin: 'https://example.invalid',
        crossSiteIframe: false,
        issuer: 'Example',
        account: 'alice@example.invalid',
        digits: 6,
        period: 30,
        currentCode: '123456',
        validUntilMs: null,
        prefillTitle: 'Example',
        prefillUsername: 'alice@example.invalid',
        prefillUrl: 'https://example.invalid/totp',
        entries: [],
        phase: WebTotpBindPhaseView.pendingConfirm(),
        canSave: true,
      );
      countdown.update(12_000, notify: false);

      await t.pumpWidget(
        MaterialApp(
          theme: keevaTheme(brightness: Brightness.light),
          home: Scaffold(
            body: WebTotpCountdownPreview(view: view, countdown: countdown),
          ),
        ),
      );
      expect(find.text('123 456'), findsOneWidget);
      expect(find.text('剩 2 秒'), findsOneWidget);

      nowMs = 11_000;
      await t.pump(const Duration(seconds: 1));
      expect(find.text('剩 1 秒'), findsOneWidget);

      nowMs = 12_000;
      await t.pump(const Duration(seconds: 1));
      expect(expired, 1);
      expect(find.text('—'), findsOneWidget);
      expect(find.text('剩 0 秒'), findsOneWidget);
    });
  });

  group('PasswordGeneratorViews', () {
    testWidgets('GeneratorResultCard displays candidate and forwards copy', (
      t,
    ) async {
      var copied = 0;
      var regenerated = 0;
      await t.pumpWidget(
        MaterialApp(
          theme: keevaTheme(brightness: Brightness.light),
          home: Scaffold(
            body: GeneratorResultCard(
              candidate: GeneratorCandidateView(
                id: BigInt.one,
                value: 'synthetic-candidate-pass',
                entropyBits: 96,
              ),
              dragging: false,
              copying: false,
              status: '',
              invalid: false,
              onRegenerate: () => regenerated++,
              onCopy: () => copied++,
            ),
          ),
        ),
      );

      expect(find.text('synthetic-candidate-pass'), findsOneWidget);
      await t.tap(find.byKey(const Key('generator-copy')));
      await t.tap(find.byKey(const Key('generator-regenerate')));
      expect(copied, 1);
      expect(regenerated, 1);
    });
  });
}
