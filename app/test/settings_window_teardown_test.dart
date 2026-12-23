import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keeva/host/effect_host.dart';
import 'package:keeva/main.dart';
import 'package:keeva/platform/platform_channel.dart';
import 'package:keeva/src/rust/api/access.dart';
import 'package:keeva/src/rust/api/remote.dart';
import 'package:keeva/src/rust/api/ui.dart';
import 'package:keeva/src/rust/api/workspace_save.dart';
import 'package:keeva/src/rust/frb_generated.dart';
import 'package:keeva/ui/ui.dart';

import 'support/access_fixture.dart';
import 'support/credentials_fixture.dart';
import 'support/library_settings_harness.dart';

class _ReleaseFixture extends CredentialsFixture {
  @override
  CommandResultView crateApiWorkspaceSaveWorkspaceClearCredentialKeyFile({
    required String session,
    required BigInt reference,
  }) {
    released.add(reference);
    return unchanged;
  }
}

class _SettingsPlatform extends PlatformChannel {
  const _SettingsPlatform() : super(windowId: 'settings');

  @override
  Stream<String> windowArguments() => const Stream.empty();
}

void main() {
  // The automated binding makes runApp synchronous. Use Flutter's normal root attachment schedule.
  LiveTestWidgetsFlutterBinding().framePolicy =
      LiveTestWidgetsFlutterBindingFramePolicy.onlyPumps;
  final api = _ReleaseFixture();
  RustLib.initMock(api: api);
  testWidgets('设置窗关闭前归还未用密钥文件，并等待未完成任务', (t) async {
    final selected = BigInt.from(51);
    api.target = const VaultSummary(
      sourceKind: VaultSourceKindView.local,
      id: 's',
      displayName: 'Synthetic',
      fileName: 's.kdbx',
      directory: '',
      readOnly: false,
      canRevealInFileManager: false,
    );
    api.phase = AccessPhase.unlocked;
    api.workspaceWriteRestriction = null;
    api.picks.add(
      CredentialKeyFileSelectionView(
        reference: selected,
        displayName: 'synthetic.keyx',
      ),
    );
    const platform = _SettingsPlatform();
    final messenger = t.binding.defaultBinaryMessenger;
    final host = EffectHost(
      platform,
      windowId: 'settings',
      observeSystemEvents: false,
    );
    final pendingRelease = Completer<CommandResultView>();
    final pendingTask = host.run(pendingRelease.future);
    await t.pumpWidget(bindSettingsWindow(host, platform));
    await t.pumpAndSettle();
    await selectLibrarySection(t, 'credentials');
    final trigger = find.descendant(
      of: settingsKey('library-credentials-key-policy'),
      matching: find.byType(KSelectionTrigger),
    );
    await t.ensureVisible(trigger);
    await t.tap(trigger);
    await t.pumpAndSettle();
    await t.tap(find.text('选择已有文件'));
    await t.pumpAndSettle();
    await tapSettings(t, 'library-credentials-key-file');
    expect(
      t.widget<KFileButton>(settingsKey('library-credentials-key-file')).label,
      'synthetic.keyx',
    );
    expect(api.released, isEmpty);
    const codec = StandardMethodCodec();
    Object? reply;
    final closing = messenger.handlePlatformMessage(
      'keeva/ui',
      codec.encodeMethodCall(
        const MethodCall('windowWillClose', {'windowId': 'settings'}),
      ),
      (data) => reply = codec.decodeEnvelope(data!),
    );
    await t.idle();
    expect(api.released, [selected]);
    expect(reply, isNull, reason: '宿主必须等待未完成任务结束');
    pendingRelease.complete(unchanged);
    await pendingTask;
    await closing;
    expect(reply, isTrue);
  });
}
