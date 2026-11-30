import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keelune/host/effect_host.dart';
import 'package:keelune/pages/app_shell.dart';
import 'package:keelune/pages/unlock_page.dart';
import 'package:keelune/platform/platform_channel.dart';
import 'package:keelune/src/rust/api/access.dart';
import 'package:keelune/src/rust/api/session.dart';
import 'package:keelune/src/rust/api/workspace_save.dart';
import 'package:keelune/src/rust/frb_generated.dart';
import 'package:keelune/theme/theme.dart';
import 'package:material_ui/material_ui.dart';

import 'support/access_fixture.dart';

void main() {
  final api = _RecoveryFixture();
  RustLib.initMock(api: api);

  Future<void> open(WidgetTester tester) async {
    api.reset();
    const platform = PlatformChannel();
    tester.binding.defaultBinaryMessenger.setMockStreamHandler(
      const EventChannel('keelune/platform/events'),
      MockStreamHandler.inline(onListen: (_, _) {}),
    );
    final host = EffectHost(platform, observeSystemEvents: false);
    addTearDown(host.dispose);
    await tester.pumpWidget(
      MaterialApp(
        theme: keeluneTheme(brightness: Brightness.light),
        home: AppShell(host: host, platform: platform),
      ),
    );
    await tester.pumpAndSettle();
  }

  testWidgets('新密钥引用原样交回挑战，错误后仍留在验证页', (tester) async {
    await open(tester);
    expect(find.byType(CandidateAuthentication), findsOneWidget);
    await tester.tap(find.byKey(const Key('choose-key-file')));
    await tester.pumpAndSettle();
    final field = find.descendant(
      of: find.byKey(const Key('candidate-password')),
      matching: find.byType(EditableText),
    );
    await tester.enterText(field, 'synthetic input');
    await tester.tap(find.byKey(const Key('verify-candidate')));
    await tester.pumpAndSettle();
    expect(api.picked, [BigInt.from(81)]);
    expect(api.submittedKeys, [
      (BigInt.from(81), RecoveryKeyFileView.selected, BigInt.from(82), true),
    ]);
    final view = tester.widget<CandidateAuthentication>(
      find.byType(CandidateAuthentication),
    );
    expect(view.passwordError, isNotNull);
    expect(tester.widget<EditableText>(field).controller.text, isEmpty);
  });

  testWidgets('取消只交回当前挑战并回到普通解锁', (tester) async {
    await open(tester);
    await tester.tap(find.byKey(const Key('cancel-candidate-authentication')));
    await tester.pumpAndSettle();
    expect(api.cancelled, [BigInt.from(81)]);
    expect(api.submittedKeys, isEmpty);
    expect(find.byType(UnlockPage), findsOneWidget);
    expect(find.byType(CandidateAuthentication), findsNothing);
  });
}

class _RecoveryFixture extends AccessFixture {
  late CredentialRecoveryChallengeView? challenge;
  final picked = <BigInt>[];
  final cancelled = <BigInt>[];
  final submittedKeys = <(BigInt, RecoveryKeyFileView, BigInt?, bool)>[];

  void reset() {
    recent = const [
      VaultSummary(
        id: 'synthetic',
        displayName: '合成库',
        fileName: 'vault.kdbx',
        directory: '/synthetic',
        readOnly: false,
      ),
    ];
    startup = 'synthetic';
    picked.clear();
    cancelled.clear();
    submittedKeys.clear();
    issue = AccessIssue(
      serial: BigInt.one,
      kind: AccessIssueKind.recovery,
      recoveryHold: RecoveryHoldView.candidateAuthentication,
    );
    challenge = CredentialRecoveryChallengeView(
      reference: BigInt.from(81),
      originalKeyFileName: '原密钥.keyx',
      busy: false,
    );
  }

  @override
  CredentialRecoveryChallengeView?
  crateApiWorkspaceSaveCredentialRecoveryChallenge() => challenge;

  @override
  CredentialPickerReplyView crateApiWorkspaceSavePickRecoveryKeyFile({
    required BigInt challenge,
  }) {
    picked.add(challenge);
    return CredentialPickerReplyView(
      effects: [],
      selection: CredentialKeyFileSelectionView(
        reference: BigInt.from(82),
        displayName: '新密钥.keyx',
      ),
    );
  }

  @override
  Future<DraftSaveReplyView> crateApiWorkspaceSaveSubmitCredentialRecovery({
    required BigInt challenge,
    required String password,
    required RecoveryKeyFileView keyFile,
    BigInt? keyFileReference,
  }) async {
    submittedKeys.add((
      challenge,
      keyFile,
      keyFileReference,
      password.isNotEmpty,
    ));
    this.challenge = CredentialRecoveryChallengeView(
      reference: challenge,
      originalKeyFileName: '原密钥.keyx',
      busy: false,
      issue: RecoveryHoldView.candidateAuthentication,
    );
    return const DraftSaveReplyView(
      effects: [],
      events: [DraftSaveEventView(kind: DraftSaveEventKindView.recoveryHeld)],
      changed: true,
    );
  }

  @override
  ReplyView crateApiWorkspaceSaveCancelCredentialRecovery({
    required BigInt challenge,
  }) {
    cancelled.add(challenge);
    this.challenge = null;
    issue = null;
    return changed;
  }
}
