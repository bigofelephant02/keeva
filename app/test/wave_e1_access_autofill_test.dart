import 'package:flutter_test/flutter_test.dart';
import 'package:keeva/pages/access_feedback.dart';
import 'package:keeva/pages/access_recovery_card.dart';
import 'package:keeva/pages/create_vault.dart';
import 'package:keeva/pages/shared/access_visuals.dart';
import 'package:keeva/pages/unlock_page.dart';
import 'package:keeva/pages/vault_info_panel.dart';
import 'package:keeva/pages/vault_picker_menu.dart';
import 'package:keeva/src/rust/api/access.dart';
import 'package:keeva/src/rust/api/remote.dart';
import 'package:keeva/src/rust/api/session_views.dart';
import 'package:keeva/src/rust/api/ui.dart';
import 'package:keeva/src/rust/api/vault.dart';
import 'package:keeva/theme/theme.dart';
import 'package:keeva/ui/ui.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  const targetA = VaultSummary(
    id: 'a',
    sourceKind: VaultSourceKindView.local,
    displayName: 'Vault A',
    fileName: 'a.kdbx',
    directory: '/synthetic',
    readOnly: false,
    canRevealInFileManager: true,
  );
  const targetB = VaultSummary(
    id: 'b',
    sourceKind: VaultSourceKindView.local,
    displayName: 'Vault B',
    fileName: 'b.kdbx',
    directory: '/synthetic',
    readOnly: false,
    canRevealInFileManager: true,
  );
  const passwordA = AccessAction(
    kind: AccessIntentKind.unlockWithPassword,
    id: 'a',
    enabled: true,
  );
  const chooseKeyA = AccessAction(
    kind: AccessIntentKind.chooseKeyFile,
    id: 'a',
    enabled: true,
  );

  Widget wrapApp(Widget child, {bool? disableAnimations}) {
    return MaterialApp(
      theme: keevaTheme(brightness: Brightness.light),
      home: Scaffold(
        body: disableAnimations == null
            ? child
            : Builder(
                builder: (context) => MediaQuery(
                  data: MediaQuery.of(context)
                      .copyWith(disableAnimations: disableAnimations),
                  child: child,
                ),
              ),
      ),
    );
  }

  group('UnlockPage TDD 3 bug fixes', () {
    testWidgets(
      'intro builds _access once in AnimatedBuilder.child and updates AccessHeading.showMark cleanly',
      (tester) async {
        await tester.pumpWidget(
          wrapApp(
            UnlockPage(
              view: const AccessView(
                phase: AccessPhase.locked,
                target: targetA,
                recent: [targetA],
                actions: [passwordA],
                autoQuickUnlockReady: false,
              ),
              onIntent: (_) {},
              onCreate: () {},
            ),
            disableAnimations: false,
          ),
        );

        // Advance past splashHold so the intro animation starts.
        await tester.pump();
        await tester.pump(
          KDurations.splashHold + const Duration(milliseconds: 20),
        );
        await tester.pump();
        expect(find.byKey(const Key('splash')), findsOneWidget);
        expect(
          tester.widget<AccessHeading>(find.byType(AccessHeading)).showMark,
          isFalse,
        );

        // Complete logoTravel; AnimatedBuilder should keep using widget.child
        // and update AccessHeading.showMark to true via status listener.
        await tester.pump();
        await tester.pump(
          KDurations.logoTravel + const Duration(milliseconds: 20),
        );
        await tester.pump();

        final animatedBuilder = tester.widget<AnimatedBuilder>(
          find
              .ancestor(
                of: find.byType(KAccessStage),
                matching: find.byType(AnimatedBuilder),
              )
              .first,
        );
        final transform = tester.widget<Transform>(
          find
              .ancestor(
                of: find.byType(KAccessStage),
                matching: find.byType(Transform),
              )
              .first,
        );
        expect(
          tester.widget<AccessHeading>(find.byType(AccessHeading)).showMark,
          isTrue,
        );
        expect(
          identical(animatedBuilder.child, transform.child),
          isTrue,
          reason: 'AnimatedBuilder must not rebuild _access inside builder',
        );

        // Constraint change after intro finishes must still reuse child.
        tester.view.physicalSize = const Size(920, 720);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);
        await tester.pump();
        final animatedAfterResize = tester.widget<AnimatedBuilder>(
          find
              .ancestor(
                of: find.byType(KAccessStage),
                matching: find.byType(AnimatedBuilder),
              )
              .first,
        );
        final transformAfterResize = tester.widget<Transform>(
          find
              .ancestor(
                of: find.byType(KAccessStage),
                matching: find.byType(Transform),
              )
              .first,
        );
        expect(
          identical(animatedAfterResize.child, transformAfterResize.child),
          isTrue,
        );
      },
    );

    testWidgets(
      'disableAnimations skips starting _hold and _intro with zero pending timers',
      (tester) async {
        tester.platformDispatcher.accessibilityFeaturesTestValue =
            const FakeAccessibilityFeatures(disableAnimations: true);
        addTearDown(
          tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
        );

        await tester.pumpWidget(
          wrapApp(
            UnlockPage(
              view: const AccessView(
                phase: AccessPhase.welcome,
                recent: [targetA],
                actions: [
                  AccessAction(kind: AccessIntentKind.openFile, enabled: true),
                ],
                autoQuickUnlockReady: false,
              ),
              onIntent: (_) {},
              onCreate: () {},
            ),
          ),
        );

        expect(find.byKey(const Key('splash')), findsNothing);
        expect(find.byKey(const Key('open')), findsOneWidget);
        expect(
          tester.widget<AccessHeading>(find.byType(AccessHeading)).showMark,
          isTrue,
        );
        expect(
          tester.binding.transientCallbackCount,
          0,
          reason: 'disableAnimations must not start _hold or _intro tickers',
        );
        expect(await tester.pumpAndSettle(), 1);
        expect(tester.binding.hasScheduledFrame, isFalse);
      },
    );

    testWidgets(
      'toggling disableAnimations to true mid-splash cancels _hold ticker cleanly',
      (tester) async {
        final disableAnimations = ValueNotifier<bool>(false);
        addTearDown(disableAnimations.dispose);

        await tester.pumpWidget(
          MaterialApp(
            theme: keevaTheme(brightness: Brightness.light),
            home: Scaffold(
              body: ValueListenableBuilder<bool>(
                valueListenable: disableAnimations,
                builder: (context, still, _) => MediaQuery(
                  data: MediaQuery.of(context)
                      .copyWith(disableAnimations: still),
                  child: UnlockPage(
                    view: const AccessView(
                      phase: AccessPhase.welcome,
                      recent: [targetA],
                      actions: [
                        AccessAction(
                          kind: AccessIntentKind.openFile,
                          enabled: true,
                        ),
                      ],
                      autoQuickUnlockReady: false,
                    ),
                    onIntent: (_) {},
                    onCreate: () {},
                  ),
                ),
              ),
            ),
          ),
        );

        await tester.pump(const Duration(milliseconds: 100));
        expect(tester.binding.transientCallbackCount, greaterThan(0));

        disableAnimations.value = true;
        await tester.pump();
        expect(find.byKey(const Key('splash')), findsNothing);
        expect(tester.binding.transientCallbackCount, 0);
        expect(await tester.pumpAndSettle(), 1);
        expect(tester.binding.hasScheduledFrame, isFalse);
      },
    );

    testWidgets(
      'toggling disableAnimations true mid-intro completes _intro at 1.0 and toggling false again does not freeze splash',
      (tester) async {
        final disableAnimations = ValueNotifier<bool>(false);
        addTearDown(disableAnimations.dispose);

        await tester.pumpWidget(
          MaterialApp(
            theme: keevaTheme(brightness: Brightness.light),
            home: Scaffold(
              body: ValueListenableBuilder<bool>(
                valueListenable: disableAnimations,
                builder: (context, still, _) => MediaQuery(
                  data: MediaQuery.of(context)
                      .copyWith(disableAnimations: still),
                  child: UnlockPage(
                    view: const AccessView(
                      phase: AccessPhase.welcome,
                      recent: [targetA],
                      actions: [
                        AccessAction(
                          kind: AccessIntentKind.openFile,
                          enabled: true,
                        ),
                      ],
                      autoQuickUnlockReady: false,
                    ),
                    onIntent: (_) {},
                    onCreate: () {},
                  ),
                ),
              ),
            ),
          ),
        );

        // Advance past splashHold so _intro begins flying, then advance mid-flight.
        await tester.pump();
        await tester.pump(
          KDurations.splashHold + const Duration(milliseconds: 20),
        );
        await tester.pump();
        expect(find.byKey(const Key('splash')), findsOneWidget);
        expect(
          tester.widget<AccessHeading>(find.byType(AccessHeading)).showMark,
          isFalse,
        );
        await tester.pump(const Duration(milliseconds: 100));
        expect(tester.binding.transientCallbackCount, greaterThan(0));

        // Toggling disableAnimations=true mid-intro must complete _intro at 1.0
        // without setState-during-build or stopped midflight state.
        disableAnimations.value = true;
        await tester.pump();
        expect(tester.takeException(), isNull);
        expect(find.byKey(const Key('splash')), findsNothing);
        expect(
          tester.widget<AccessHeading>(find.byType(AccessHeading)).showMark,
          isTrue,
        );
        expect(tester.binding.transientCallbackCount, 0);

        // Toggling disableAnimations back to false must not revive a frozen splash.
        disableAnimations.value = false;
        await tester.pump();
        expect(tester.takeException(), isNull);
        expect(find.byKey(const Key('splash')), findsNothing);
        expect(
          tester.widget<AccessHeading>(find.byType(AccessHeading)).showMark,
          isTrue,
        );
        expect(tester.binding.transientCallbackCount, 0);
        expect(await tester.pumpAndSettle(), 1);
      },
    );

    testWidgets(
      'stale error override resets on issue==null and _unlock, gates by issue.id and _busy, and tracks unavailableReason',
      (tester) async {
        tester.platformDispatcher.accessibilityFeaturesTestValue =
            const FakeAccessibilityFeatures(disableAnimations: true);
        addTearDown(
          tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
        );

        final view = ValueNotifier<AccessView>(
          AccessView(
            phase: AccessPhase.locked,
            target: targetA,
            recent: const [targetA, targetB],
            actions: const [passwordA, chooseKeyA],
            issue: AccessIssue(
              serial: BigInt.one,
              id: 'a',
              kind: AccessIssueKind.password,
              openError: OpenErrorView.wrongPassword,
            ),
            autoQuickUnlockReady: false,
          ),
        );
        addTearDown(view.dispose);

        await tester.pumpWidget(
          wrapApp(
            ValueListenableBuilder<AccessView>(
              valueListenable: view,
              builder: (_, v, _) =>
                  UnlockPage(view: v, onIntent: (_) {}, onCreate: () {}),
            ),
          ),
        );
        await tester.pump();

        const wrongText = '主密码或密钥文件不正确，请确认后重试；如均无误，请检查文件是否被修改';
        expect(find.text(wrongText), findsOneWidget);

        // Editing hides the current issue.
        await tester.enterText(find.byKey(const Key('password')), 'draft-1');
        await tester.pump();
        expect(find.text(wrongText), findsNothing);

        // Clearing issue then receiving same serial again must show the error.
        view.value = const AccessView(
          phase: AccessPhase.locked,
          target: targetA,
          recent: [targetA, targetB],
          actions: [passwordA, chooseKeyA],
          issue: null,
          autoQuickUnlockReady: false,
        );
        await tester.pump();
        view.value = AccessView(
          phase: AccessPhase.locked,
          target: targetA,
          recent: const [targetA, targetB],
          actions: const [passwordA, chooseKeyA],
          issue: AccessIssue(
            serial: BigInt.one,
            id: 'a',
            kind: AccessIssueKind.password,
            openError: OpenErrorView.wrongPassword,
          ),
          autoQuickUnlockReady: false,
        );
        await tester.pump();
        expect(find.text(wrongText), findsOneWidget);

        // Editing hides error again, then submitting _unlock resets _editedSinceIssue.
        await tester.enterText(find.byKey(const Key('password')), 'draft-2');
        await tester.pump();
        expect(find.text(wrongText), findsNothing);
        await tester.tap(find.byKey(const Key('unlock')));
        await tester.pump();
        expect(find.text(wrongText), findsOneWidget);

        // Issue belonging to a different target id must not display on targetA.
        view.value = AccessView(
          phase: AccessPhase.locked,
          target: targetA,
          recent: const [targetA, targetB],
          actions: const [passwordA, chooseKeyA],
          issue: AccessIssue(
            serial: BigInt.two,
            id: 'b',
            kind: AccessIssueKind.password,
            openError: OpenErrorView.wrongPassword,
          ),
          autoQuickUnlockReady: false,
        );
        await tester.pump();
        expect(find.text(wrongText), findsNothing);

        view.value = AccessView(
          phase: AccessPhase.locked,
          target: targetA,
          recent: const [targetA, targetB],
          actions: const [passwordA, chooseKeyA],
          issue: AccessIssue(
            serial: BigInt.from(3),
            id: 'b',
            kind: AccessIssueKind.keyFile,
            openError: OpenErrorView.invalidKeyFile,
          ),
          autoQuickUnlockReady: false,
        );
        await tester.pump();
        expect(find.byKey(const Key('key-file-error')), findsNothing);

        // Busy phase must suppress field errors.
        view.value = AccessView(
          phase: AccessPhase.unlocking,
          target: targetA,
          recent: const [targetA, targetB],
          actions: const [passwordA, chooseKeyA],
          issue: AccessIssue(
            serial: BigInt.from(4),
            id: 'a',
            kind: AccessIssueKind.password,
            openError: OpenErrorView.wrongPassword,
          ),
          autoQuickUnlockReady: false,
        );
        await tester.pump();
        expect(find.text(wrongText), findsNothing);

        // Transitioning unavailableReason between two non-null reasons focuses trigger.
        const lostNotFound = VaultSummary(
          id: 'a',
          sourceKind: VaultSourceKindView.local,
          displayName: 'Vault A',
          fileName: 'a.kdbx',
          directory: '/synthetic',
          readOnly: false,
          unavailableReason: UnavailableReasonView.notFound,
          canRevealInFileManager: false,
        );
        const lostPermission = VaultSummary(
          id: 'a',
          sourceKind: VaultSourceKindView.local,
          displayName: 'Vault A',
          fileName: 'a.kdbx',
          directory: '/synthetic',
          readOnly: false,
          unavailableReason: UnavailableReasonView.permissionDenied,
          canRevealInFileManager: false,
        );
        view.value = const AccessView(
          phase: AccessPhase.locked,
          target: lostNotFound,
          recent: [lostNotFound],
          actions: [],
          recovery: AccessRecoveryView(
            reason: UnavailableReasonView.notFound,
            actions: [
              RecoveryActionView(
                kind: RecoveryActionKindView.retry(),
                id: 'a',
                enabled: true,
                isPrimary: true,
              ),
            ],
          ),
          autoQuickUnlockReady: false,
        );
        await tester.pump();
        FocusManager.instance.primaryFocus?.unfocus();
        await tester.pump();
        expect(
          tester
              .widget<KSelectionTrigger>(find.byKey(const Key('vault-trigger')))
              .focusNode!
              .hasFocus,
          isFalse,
        );

        view.value = const AccessView(
          phase: AccessPhase.locked,
          target: lostPermission,
          recent: [lostPermission],
          actions: [],
          recovery: AccessRecoveryView(
            reason: UnavailableReasonView.permissionDenied,
            actions: [
              RecoveryActionView(
                kind: RecoveryActionKindView.pickOriginalFile(),
                id: 'a',
                enabled: true,
                isPrimary: true,
              ),
            ],
          ),
          autoQuickUnlockReady: false,
        );
        await tester.pump();
        expect(
          tester
              .widget<KSelectionTrigger>(find.byKey(const Key('vault-trigger')))
              .focusNode!
              .hasFocus,
          isTrue,
        );
      },
    );

    testWidgets(
      'stale issue for another target does not show toast in postFrameCallback',
      (tester) async {
        tester.platformDispatcher.accessibilityFeaturesTestValue =
            const FakeAccessibilityFeatures(disableAnimations: true);
        addTearDown(
          tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
        );

        final view = ValueNotifier<AccessView>(
          const AccessView(
            phase: AccessPhase.locked,
            target: targetA,
            recent: [targetA, targetB],
            actions: [passwordA],
            autoQuickUnlockReady: false,
          ),
        );
        addTearDown(view.dispose);

        await tester.pumpWidget(
          wrapApp(
            ValueListenableBuilder<AccessView>(
              valueListenable: view,
              builder: (_, v, _) =>
                  UnlockPage(view: v, onIntent: (_) {}, onCreate: () {}),
            ),
          ),
        );
        await tester.pump();

        view.value = AccessView(
          phase: AccessPhase.locked,
          target: targetA,
          recent: const [targetA, targetB],
          actions: const [passwordA],
          issue: AccessIssue(
            serial: BigInt.from(9),
            id: 'b',
            kind: AccessIssueKind.open,
            openError: OpenErrorView.corrupted,
          ),
          autoQuickUnlockReady: false,
        );
        await tester.pump();
        await tester.pump();
        expect(find.byType(KStatusToast), findsNothing);
      },
    );
  });

  group('Nullable names & fallback labels', () {
    test('VaultLabel.label and createFailureText use fallback labels', () {
      const bothPresent = VaultSummary(
        id: '1',
        sourceKind: VaultSourceKindView.local,
        displayName: '  Work  ',
        fileName: 'work.kdbx',
        directory: '',
        readOnly: false,
        canRevealInFileManager: true,
      );
      const fileOnly = VaultSummary(
        id: '2',
        sourceKind: VaultSourceKindView.local,
        displayName: '   ',
        fileName: 'family.2026.kdbx',
        directory: '',
        readOnly: false,
        canRevealInFileManager: true,
      );
      const neither = VaultSummary(
        id: '3',
        sourceKind: VaultSourceKindView.local,
        displayName: null,
        fileName: null,
        directory: '',
        readOnly: false,
        canRevealInFileManager: true,
      );

      expect(bothPresent.label, 'Work');
      expect(fileOnly.label, 'family.2026.kdbx');
      expect(neither.label, '未命名密码库');

      expect(
        createFailureText(
          OpenErrorView.io,
          const CreatedKeyFileStateView.saved(displayName: null),
        ),
        '读取密码库失败，请检查文件状态后重试\n密钥文件「未命名文件」已保存，不会自动删除',
      );
      expect(
        createFailureText(
          OpenErrorView.io,
          const CreatedKeyFileStateView.uncertain(displayName: '  '),
        ),
        '读取密码库失败，请检查文件状态后重试\n密钥文件「未命名文件」可能已创建，请检查目标位置',
      );
      expect(
        createFailureText(
          OpenErrorView.alreadyExists,
          const CreatedKeyFileStateView.saved(displayName: 'Backup.keyx'),
        ),
        '文件已存在，请更换文件名\n密钥文件「Backup.keyx」已保存，不会自动删除',
      );
    });

    testWidgets(
      'VaultInfoPanel and VaultPickerMenu use fallbackFileName for null fileName',
      (tester) async {
        tester.platformDispatcher.accessibilityFeaturesTestValue =
            const FakeAccessibilityFeatures(disableAnimations: true);
        addTearDown(
          tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
        );

        const missingName = VaultSummary(
          id: 'missing',
          sourceKind: VaultSourceKindView.local,
          displayName: null,
          fileName: null,
          directory: '/synthetic',
          readOnly: false,
          unavailableReason: UnavailableReasonView.permissionDenied,
          canRevealInFileManager: false,
        );

        await tester.pumpWidget(
          wrapApp(
            VaultInfoPanel(
              vault: missingName,
              anchor: const Rect.fromLTWH(20, 20, 40, 40),
              groupId: Object(),
              alwaysShowFileName: true,
              onClose: () {},
            ),
          ),
        );
        expect(find.text('未命名文件'), findsOneWidget);
        expect(find.textContaining('null'), findsNothing);

        await tester.pumpWidget(
          wrapApp(
            VaultPickerMenu(
              target: missingName,
              recent: const [missingName],
              actions: const [],
              busy: false,
              canOpen: true,
              onSelectRecent: (_) {},
              onOpenSource: () {},
              onCreateVault: () {},
              onIntent: (_) {},
            ),
          ),
        );
        expect(
          tester.widget<Text>(find.byKey(const Key('selected-vault'))).data,
          '未命名文件',
        );
      },
    );
  });

  group('AccessRecoveryCard & UnlockPage recovery projection', () {
    testWidgets(
      'renders Core recovery actions in exact order and handles all 6 variants without UI overrides',
      (tester) async {
        final intents = <AccessIntent>[];
        final webdavReauths = <String>[];
        var openedOther = 0;

        const target = VaultSummary(
          id: 'v-target',
          sourceKind: VaultSourceKindView.local,
          displayName: 'Target',
          fileName: 'target.kdbx',
          directory: '/synthetic',
          readOnly: false,
          unavailableReason: UnavailableReasonView.permissionDenied,
          canRevealInFileManager: false,
        );

        const recovery = AccessRecoveryView(
          reason: UnavailableReasonView.authExpired,
          actions: [
            RecoveryActionView(
              kind: RecoveryActionKindView.chooseAnother(),
              id: null,
              enabled: true,
              isPrimary: true,
            ),
            RecoveryActionView(
              kind: RecoveryActionKindView.openOfflineCache(),
              id: 'override-cache',
              enabled: true,
              isPrimary: false,
            ),
            RecoveryActionView(
              kind: RecoveryActionKindView.retry(),
              id: null,
              enabled: false,
              isPrimary: false,
            ),
            RecoveryActionView(
              kind: RecoveryActionKindView.reauthorizeWebDav(
                connectionId: 'dav-conn-1',
              ),
              id: 'override-dav',
              enabled: true,
              isPrimary: false,
            ),
          ],
        );

        await tester.pumpWidget(
          wrapApp(
            AccessRecoveryCard(
              target: target,
              recovery: recovery,
              busy: false,
              onOpenOther: () => openedOther++,
              onIntent: intents.add,
              onReauthorizeWebdav: webdavReauths.add,
            ),
          ),
        );

        expect(find.text('连接授权已失效，请重新授权'), findsOneWidget);

        final reselectTop = tester
            .getTopLeft(find.byKey(const Key('reselect')))
            .dy;
        final cacheTop = tester
            .getTopLeft(find.byKey(const Key('offline-cache')))
            .dy;
        final retryTop = tester.getTopLeft(find.byKey(const Key('retry'))).dy;
        final reauthTop = tester
            .getTopLeft(find.byKey(const Key('reauthorize')))
            .dy;
        expect(reselectTop, lessThan(cacheTop));
        expect(cacheTop, lessThan(retryTop));
        expect(retryTop, lessThan(reauthTop));

        expect(
          tester.widget<KButton>(find.byKey(const Key('reselect'))).kind,
          KButtonKind.primary,
        );
        expect(
          tester.widget<KButton>(find.byKey(const Key('offline-cache'))).kind,
          KButtonKind.tonal,
        );
        expect(
          tester.widget<KButton>(find.byKey(const Key('retry'))).onPressed,
          isNull,
        );

        await tester.tap(find.byKey(const Key('reselect')));
        await tester.tap(find.byKey(const Key('offline-cache')));
        await tester.tap(find.byKey(const Key('reauthorize')));
        expect(openedOther, 1);
        expect(intents, const [
          AccessIntent(
            kind: AccessIntentKind.openOfflineCache,
            id: 'override-cache',
          ),
        ]);
        expect(webdavReauths, ['dav-conn-1']);

        // Verify PickOriginalFile and enabled Retry.
        intents.clear();
        await tester.pumpWidget(
          wrapApp(
            AccessRecoveryCard(
              target: target,
              recovery: const AccessRecoveryView(
                reason: UnavailableReasonView.notFound,
                actions: [
                  RecoveryActionView(
                    kind: RecoveryActionKindView.pickOriginalFile(),
                    id: 'pick-id',
                    enabled: true,
                    isPrimary: true,
                  ),
                  RecoveryActionView(
                    kind: RecoveryActionKindView.retry(),
                    id: null,
                    enabled: true,
                    isPrimary: false,
                  ),
                ],
              ),
              busy: false,
              onOpenOther: () {},
              onIntent: intents.add,
            ),
          ),
        );

        await tester.tap(find.text('选择原文件…'));
        await tester.tap(find.byKey(const Key('retry')));
        expect(intents, const [
          AccessIntent(kind: AccessIntentKind.reauthorize, id: 'pick-id'),
          AccessIntent(kind: AccessIntentKind.retry, id: 'v-target'),
        ]);

        // Verify ReauthorizeDropbox falls back to target.id when action.id is null.
        intents.clear();
        await tester.pumpWidget(
          wrapApp(
            AccessRecoveryCard(
              target: target,
              recovery: const AccessRecoveryView(
                reason: UnavailableReasonView.authExpired,
                actions: [
                  RecoveryActionView(
                    kind: RecoveryActionKindView.reauthorizeDropbox(),
                    id: null,
                    enabled: true,
                    isPrimary: true,
                  ),
                ],
              ),
              busy: false,
              onOpenOther: () {},
              onIntent: intents.add,
            ),
          ),
        );

        await tester.tap(find.text('重新授权'));
        expect(intents, const [
          AccessIntent(kind: AccessIntentKind.reauthorize, id: 'v-target'),
        ]);
      },
    );

    testWidgets(
      'ReauthorizeWebDav button is enabled only when action.enabled && onReauthorizeWebdav != null',
      (tester) async {
        const target = VaultSummary(
          id: 'v-dav',
          sourceKind: VaultSourceKindView.webDav,
          displayName: 'DAV',
          fileName: 'dav.kdbx',
          directory: '/synthetic',
          readOnly: false,
          unavailableReason: UnavailableReasonView.authExpired,
          canRevealInFileManager: false,
        );
        const enabledAction = RecoveryActionView(
          kind: RecoveryActionKindView.reauthorizeWebDav(
            connectionId: 'dav-conn-1',
          ),
          id: null,
          enabled: true,
          isPrimary: true,
        );

        await tester.pumpWidget(
          wrapApp(
            AccessRecoveryCard(
              target: target,
              recovery: const AccessRecoveryView(
                reason: UnavailableReasonView.authExpired,
                actions: [enabledAction],
              ),
              busy: false,
              onOpenOther: () {},
              onIntent: (_) {},
              onReauthorizeWebdav: null,
            ),
          ),
        );
        expect(
          tester
              .widget<KButton>(find.byKey(const Key('reauthorize')))
              .onPressed,
          isNull,
        );

        final called = <String>[];
        await tester.pumpWidget(
          wrapApp(
            AccessRecoveryCard(
              target: target,
              recovery: const AccessRecoveryView(
                reason: UnavailableReasonView.authExpired,
                actions: [
                  RecoveryActionView(
                    kind: RecoveryActionKindView.reauthorizeWebDav(
                      connectionId: 'dav-conn-1',
                    ),
                    id: null,
                    enabled: false,
                    isPrimary: true,
                  ),
                ],
              ),
              busy: false,
              onOpenOther: () {},
              onIntent: (_) {},
              onReauthorizeWebdav: called.add,
            ),
          ),
        );
        expect(
          tester
              .widget<KButton>(find.byKey(const Key('reauthorize')))
              .onPressed,
          isNull,
        );

        await tester.pumpWidget(
          wrapApp(
            AccessRecoveryCard(
              target: target,
              recovery: const AccessRecoveryView(
                reason: UnavailableReasonView.authExpired,
                actions: [enabledAction],
              ),
              busy: false,
              onOpenOther: () {},
              onIntent: (_) {},
              onReauthorizeWebdav: called.add,
            ),
          ),
        );
        expect(
          tester
              .widget<KButton>(find.byKey(const Key('reauthorize')))
              .onPressed,
          isNotNull,
        );
        await tester.tap(find.byKey(const Key('reauthorize')));
        expect(called, ['dav-conn-1']);
      },
    );

    testWidgets(
      'UnlockPage uses recovery?.reason over target.unavailableReason for heading and banner',
      (tester) async {
        tester.platformDispatcher.accessibilityFeaturesTestValue =
            const FakeAccessibilityFeatures(disableAnimations: true);
        addTearDown(
          tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
        );

        const target = VaultSummary(
          id: 'v1',
          sourceKind: VaultSourceKindView.local,
          displayName: 'Vault',
          fileName: 'v1.kdbx',
          directory: '/synthetic',
          readOnly: false,
          unavailableReason: UnavailableReasonView.unreadable,
          canRevealInFileManager: false,
        );

        await tester.pumpWidget(
          wrapApp(
            UnlockPage(
              view: const AccessView(
                phase: AccessPhase.locked,
                target: target,
                recent: [target],
                actions: [],
                recovery: AccessRecoveryView(
                  reason: UnavailableReasonView.networkUnavailable,
                  actions: [],
                ),
                autoQuickUnlockReady: false,
              ),
              onIntent: (_) {},
              onCreate: () {},
            ),
          ),
        );

        expect(find.text('无法连接远端'), findsOneWidget);
        expect(find.text('请检查网络连接后重试'), findsOneWidget);
      },
    );

    testWidgets(
      'AccessRecoveryCard busy shows one spinner on primary fallback and disables all buttons',
      (tester) async {
        final intents = <AccessIntent>[];
        var openedOther = 0;

        const target = VaultSummary(
          id: 'v-busy',
          sourceKind: VaultSourceKindView.dropbox,
          displayName: 'Dropbox Vault',
          fileName: 'dropbox.kdbx',
          directory: '/synthetic',
          readOnly: false,
          unavailableReason: UnavailableReasonView.authExpired,
          canRevealInFileManager: false,
        );

        const recovery = AccessRecoveryView(
          reason: UnavailableReasonView.authExpired,
          actions: [
            RecoveryActionView(
              kind: RecoveryActionKindView.reauthorizeDropbox(),
              id: null,
              enabled: true,
              isPrimary: true,
            ),
            RecoveryActionView(
              kind: RecoveryActionKindView.retry(),
              id: null,
              enabled: true,
              isPrimary: false,
            ),
            RecoveryActionView(
              kind: RecoveryActionKindView.chooseAnother(),
              id: null,
              enabled: true,
              isPrimary: false,
            ),
          ],
        );

        await tester.pumpWidget(
          wrapApp(
            AccessRecoveryCard(
              target: target,
              recovery: recovery,
              busy: true,
              onOpenOther: () => openedOther++,
              onIntent: intents.add,
            ),
          ),
        );
        await tester.pump();

        expect(find.byType(KSpinner), findsOneWidget);
        expect(
          find.descendant(
            of: find.byKey(const Key('reauthorize')),
            matching: find.byType(KSpinner),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: find.byKey(const Key('retry')),
            matching: find.byType(KSpinner),
          ),
          findsNothing,
        );
        expect(
          find.descendant(
            of: find.byKey(const Key('reselect')),
            matching: find.byType(KSpinner),
          ),
          findsNothing,
        );

        for (final key in const [
          Key('reauthorize'),
          Key('retry'),
          Key('reselect'),
        ]) {
          expect(tester.widget<KButton>(find.byKey(key)).onPressed, isNull);
          await tester.tap(find.byKey(key));
        }
        await tester.pump();

        expect(intents, isEmpty);
        expect(openedOther, 0);
      },
    );

    testWidgets(
      'AccessRecoveryCard busyAction highlights matching action and falls back to primary when missing',
      (tester) async {
        const target = VaultSummary(
          id: 'v-busy-match',
          sourceKind: VaultSourceKindView.webDav,
          displayName: 'DAV Vault',
          fileName: 'dav.kdbx',
          directory: '/synthetic',
          readOnly: false,
          unavailableReason: UnavailableReasonView.authExpired,
          canRevealInFileManager: false,
        );
        const recovery = AccessRecoveryView(
          reason: UnavailableReasonView.authExpired,
          actions: [
            RecoveryActionView(
              kind: RecoveryActionKindView.reauthorizeWebDav(
                connectionId: 'dav-1',
              ),
              id: null,
              enabled: true,
              isPrimary: true,
            ),
            RecoveryActionView(
              kind: RecoveryActionKindView.retry(),
              id: null,
              enabled: true,
              isPrimary: false,
            ),
            RecoveryActionView(
              kind: RecoveryActionKindView.chooseAnother(),
              id: null,
              enabled: true,
              isPrimary: false,
            ),
          ],
        );

        await tester.pumpWidget(
          wrapApp(
            AccessRecoveryCard(
              target: target,
              recovery: recovery,
              busy: true,
              busyAction: const RecoveryActionKindView.retry(),
              onOpenOther: () {},
              onIntent: (_) {},
              onReauthorizeWebdav: (_) {},
            ),
          ),
        );
        await tester.pump();

        expect(find.byType(KSpinner), findsOneWidget);
        expect(
          find.descendant(
            of: find.byKey(const Key('retry')),
            matching: find.byType(KSpinner),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: find.byKey(const Key('reauthorize')),
            matching: find.byType(KSpinner),
          ),
          findsNothing,
        );
        for (final key in const [
          Key('reauthorize'),
          Key('retry'),
          Key('reselect'),
        ]) {
          expect(tester.widget<KButton>(find.byKey(key)).onPressed, isNull);
        }

        // Unmatched busyAction (different WebDAV connectionId) falls back to primary.
        await tester.pumpWidget(
          wrapApp(
            AccessRecoveryCard(
              target: target,
              recovery: recovery,
              busy: true,
              busyAction: const RecoveryActionKindView.reauthorizeWebDav(
                connectionId: 'dav-other',
              ),
              onOpenOther: () {},
              onIntent: (_) {},
              onReauthorizeWebdav: (_) {},
            ),
          ),
        );
        await tester.pump();

        expect(find.byType(KSpinner), findsOneWidget);
        expect(
          find.descendant(
            of: find.byKey(const Key('reauthorize')),
            matching: find.byType(KSpinner),
          ),
          findsOneWidget,
        );
      },
    );

    testWidgets(
      'UnlockPage keeps clicked secondary retry spinner during Checking and clears on non-busy or target change',
      (tester) async {
        tester.platformDispatcher.accessibilityFeaturesTestValue =
            const FakeAccessibilityFeatures(disableAnimations: true);
        addTearDown(
          tester.platformDispatcher.clearAccessibilityFeaturesTestValue,
        );

        const targetDropboxA = VaultSummary(
          id: 'dbx-a',
          sourceKind: VaultSourceKindView.dropbox,
          displayName: 'Dropbox A',
          fileName: 'a.kdbx',
          directory: '/synthetic',
          readOnly: false,
          unavailableReason: UnavailableReasonView.authExpired,
          canRevealInFileManager: false,
        );
        const targetDropboxB = VaultSummary(
          id: 'dbx-b',
          sourceKind: VaultSourceKindView.dropbox,
          displayName: 'Dropbox B',
          fileName: 'b.kdbx',
          directory: '/synthetic',
          readOnly: false,
          unavailableReason: UnavailableReasonView.authExpired,
          canRevealInFileManager: false,
        );
        const recovery = AccessRecoveryView(
          reason: UnavailableReasonView.authExpired,
          actions: [
            RecoveryActionView(
              kind: RecoveryActionKindView.reauthorizeDropbox(),
              id: null,
              enabled: true,
              isPrimary: true,
            ),
            RecoveryActionView(
              kind: RecoveryActionKindView.retry(),
              id: null,
              enabled: true,
              isPrimary: false,
            ),
            RecoveryActionView(
              kind: RecoveryActionKindView.chooseAnother(),
              id: null,
              enabled: true,
              isPrimary: false,
            ),
          ],
        );

        final intents = <AccessIntent>[];
        final view = ValueNotifier<AccessView>(
          const AccessView(
            phase: AccessPhase.locked,
            target: targetDropboxA,
            recent: [targetDropboxA, targetDropboxB],
            actions: [],
            recovery: recovery,
            autoQuickUnlockReady: false,
          ),
        );
        addTearDown(view.dispose);

        await tester.pumpWidget(
          wrapApp(
            ValueListenableBuilder<AccessView>(
              valueListenable: view,
              builder: (_, v, _) =>
                  UnlockPage(view: v, onIntent: intents.add, onCreate: () {}),
            ),
          ),
        );
        await tester.pump();

        await tester.tap(find.byKey(const Key('retry')));
        expect(intents, const [
          AccessIntent(kind: AccessIntentKind.retry, id: 'dbx-a'),
        ]);

        view.value = const AccessView(
          phase: AccessPhase.checking,
          target: targetDropboxA,
          recent: [targetDropboxA, targetDropboxB],
          actions: [],
          recovery: recovery,
          autoQuickUnlockReady: false,
        );
        await tester.pump();

        expect(find.byType(KSpinner), findsOneWidget);
        expect(
          find.descendant(
            of: find.byKey(const Key('retry')),
            matching: find.byType(KSpinner),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: find.byKey(const Key('reauthorize')),
            matching: find.byType(KSpinner),
          ),
          findsNothing,
        );
        for (final key in const [
          Key('reauthorize'),
          Key('retry'),
          Key('reselect'),
        ]) {
          expect(tester.widget<KButton>(find.byKey(key)).onPressed, isNull);
        }

        // Clearing on !_busy prevents stale spinner action on next check.
        view.value = const AccessView(
          phase: AccessPhase.locked,
          target: targetDropboxA,
          recent: [targetDropboxA, targetDropboxB],
          actions: [],
          recovery: recovery,
          autoQuickUnlockReady: false,
        );
        await tester.pump();
        expect(find.byType(KSpinner), findsNothing);
        expect(
          tester
              .widget<KButton>(find.byKey(const Key('reauthorize')))
              .onPressed,
          isNotNull,
        );

        view.value = const AccessView(
          phase: AccessPhase.checking,
          target: targetDropboxA,
          recent: [targetDropboxA, targetDropboxB],
          actions: [],
          recovery: recovery,
          autoQuickUnlockReady: false,
        );
        await tester.pump();
        expect(
          find.descendant(
            of: find.byKey(const Key('reauthorize')),
            matching: find.byType(KSpinner),
          ),
          findsOneWidget,
        );

        // Switching target clears clicked recovery action even if next view is checking.
        view.value = const AccessView(
          phase: AccessPhase.locked,
          target: targetDropboxA,
          recent: [targetDropboxA, targetDropboxB],
          actions: [],
          recovery: recovery,
          autoQuickUnlockReady: false,
        );
        await tester.pump();
        await tester.tap(find.byKey(const Key('retry')));
        view.value = const AccessView(
          phase: AccessPhase.checking,
          target: targetDropboxA,
          recent: [targetDropboxA, targetDropboxB],
          actions: [],
          recovery: recovery,
          autoQuickUnlockReady: false,
        );
        await tester.pump();
        expect(
          find.descendant(
            of: find.byKey(const Key('retry')),
            matching: find.byType(KSpinner),
          ),
          findsOneWidget,
        );

        view.value = const AccessView(
          phase: AccessPhase.checking,
          target: targetDropboxB,
          recent: [targetDropboxA, targetDropboxB],
          actions: [],
          recovery: recovery,
          autoQuickUnlockReady: false,
        );
        await tester.pump();
        expect(find.byType(KSpinner), findsOneWidget);
        expect(
          find.descendant(
            of: find.byKey(const Key('reauthorize')),
            matching: find.byType(KSpinner),
          ),
          findsOneWidget,
        );
        expect(
          find.descendant(
            of: find.byKey(const Key('retry')),
            matching: find.byType(KSpinner),
          ),
          findsNothing,
        );
      },
    );
  });

  group('CreateVaultForm pending key-file hint & validated runner', () {
    testWidgets(
      'shows live pending key-file hint and submits via createVaultValidated seam',
      (tester) async {
        final calls = <({String name, bool generateKeyFile})>[];
        await tester.pumpWidget(
          wrapApp(
            CreateVaultForm(
              onCancel: () {},
              createVault:
                  ({
                    required name,
                    required master,
                    required confirmation,
                    required generateKeyFile,
                    required destination,
                  }) async {
                    calls.add((name: name, generateKeyFile: generateKeyFile));
                    return CommandResultView(
                      stateSeq: BigInt.zero,
                      changed: false,
                      events: [],
                    );
                  },
            ),
          ),
        );

        expect(find.byKey(const Key('create-key-file-hint')), findsNothing);
        await tester.tap(find.byKey(const Key('create-key-file')));
        await tester.pump();

        expect(
          tester
              .widget<Text>(find.byKey(const Key('create-key-file-hint')))
              .data,
          '将同时生成 密钥文件.keyx',
        );

        await tester.enterText(
          find.byKey(const Key('create-name')),
          '  Family Vault  ',
        );
        await tester.pump();
        expect(
          tester
              .widget<Text>(find.byKey(const Key('create-key-file-hint')))
              .data,
          '将同时生成 Family Vault.keyx',
        );

        final hintTop = tester
            .getTopLeft(find.byKey(const Key('create-key-file-hint')))
            .dy;
        final noticeTop = tester
            .getTopLeft(find.byKey(const Key('create-notice')))
            .dy;
        expect(hintTop, lessThan(noticeTop));

        await tester.enterText(find.byKey(const Key('create-name')), '   ');
        await tester.pump();
        expect(
          tester
              .widget<Text>(find.byKey(const Key('create-key-file-hint')))
              .data,
          '将同时生成 密钥文件.keyx',
        );

        await tester.enterText(
          find.byKey(const Key('create-name')),
          'VaultOne',
        );
        await tester.pump();
        await tester.ensureVisible(find.byKey(const Key('create-submit')));
        await tester.tap(find.byKey(const Key('create-submit')));
        await tester.pump();
        expect(calls, [(name: 'VaultOne', generateKeyFile: true)]);
      },
    );
  });

  group('VaultPickerMenu safe overlay and dialog route cleanup', () {
    testWidgets(
      'disposing while desktop info OverlayEntry is open does not throw',
      (tester) async {
        await tester.pumpWidget(
          wrapApp(
            VaultPickerMenu(
              target: targetA,
              recent: const [targetA],
              actions: const [
                AccessAction(
                  kind: AccessIntentKind.selectRecent,
                  id: 'a',
                  enabled: true,
                ),
              ],
              busy: false,
              canOpen: true,
              onSelectRecent: (_) {},
              onOpenSource: () {},
              onCreateVault: () {},
              onIntent: (_) {},
            ),
          ),
        );

        await tester.tap(find.byKey(const Key('vault-trigger')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('info-a')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('vault-info-panel')), findsOneWidget);

        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'disposing while compact info DialogRoute is open with detached Navigator does not throw',
      (tester) async {
        tester.view.physicalSize = const Size(390, 800);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);

        await tester.pumpWidget(
          wrapApp(
            VaultPickerMenu(
              target: targetA,
              recent: const [targetA],
              actions: const [
                AccessAction(
                  kind: AccessIntentKind.selectRecent,
                  id: 'a',
                  enabled: true,
                ),
              ],
              busy: false,
              canOpen: true,
              onSelectRecent: (_) {},
              onOpenSource: () {},
              onCreateVault: () {},
              onIntent: (_) {},
            ),
          ),
        );

        await tester.tap(find.byKey(const Key('vault-trigger')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('info-a')));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('vault-info-panel')), findsOneWidget);

        // Detach the entire MaterialApp / Navigator while the dialog route is open.
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pump();
        expect(tester.takeException(), isNull);
      },
    );

    testWidgets(
      'compact info DialogRoute captures KModalBlurScope from showKBottomSheet and skips duplicate BackdropFilter',
      (tester) async {
        tester.view.physicalSize = const Size(390, 800);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.reset);

        await tester.pumpWidget(
          MaterialApp(
            theme: keevaTheme(
              brightness: Brightness.light,
              surfaceMaterial: KSurfaceMaterial.liquid,
            ),
            home: Scaffold(
              body: VaultPickerMenu(
                target: targetA,
                recent: const [targetA],
                actions: const [
                  AccessAction(
                    kind: AccessIntentKind.selectRecent,
                    id: 'a',
                    enabled: true,
                  ),
                ],
                busy: false,
                canOpen: true,
                onSelectRecent: (_) {},
                onOpenSource: () {},
                onCreateVault: () {},
                onIntent: (_) {},
              ),
            ),
          ),
        );

        await tester.tap(find.byKey(const Key('vault-trigger')));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('info-a')));
        await tester.pumpAndSettle();

        final panel = find.byKey(const Key('vault-info-panel'));
        expect(panel, findsOneWidget);
        expect(KModalBlurScope.of(tester.element(panel)), isTrue);
        expect(
          find.descendant(
            of: find.byType(VaultInfoPanel),
            matching: find.byType(BackdropFilter),
          ),
          findsNothing,
        );
      },
    );
  });
}
