import 'package:keelune/src/rust/api/remote.dart';

import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keelune/host/effect_host.dart';
import 'package:keelune/main.dart';
import 'package:keelune/platform/platform_channel.dart';
import 'package:keelune/src/rust/api/access.dart';
import 'package:keelune/src/rust/api/session_views.dart';
import 'package:keelune/src/rust/api/workspace_save.dart';
import 'package:keelune/src/rust/frb_generated.dart';
import 'package:keelune/ui/ui.dart';

import 'support/credentials_fixture.dart';
import 'support/library_settings_harness.dart';

class _ReleaseFixture extends CredentialsFixture {
  @override
  ReplyView crateApiWorkspaceSaveWorkspaceClearCredentialKeyFile({
    required String session,
    required BigInt reference,
  }) {
    released.add(reference);
    return const ReplyView(
      changed: false,
      effects: [EffectView.releaseReference(reference: 'synthetic-key')],
      events: [],
    );
  }
}

class _PendingReleasePlatform extends PlatformChannel {
  final receipt = Completer<void>();
  final releases = <String>[];

  @override
  Stream<String> windowArguments() => const Stream.empty();

  @override
  Stream<void> stateChanges() => const Stream.empty();

  @override
  Future<void> releaseReference(String reference) {
    releases.add(reference);
    return receipt.future;
  }
}

void main() {
  // The automated binding makes runApp synchronous. Use Flutter's normal root attachment schedule.
  LiveTestWidgetsFlutterBinding().framePolicy =
      LiveTestWidgetsFlutterBindingFramePolicy.onlyPumps;
  final api = _ReleaseFixture();
  RustLib.initMock(api: api);
  testWidgets('设置窗关闭前归还未用密钥文件，并等待平台释放回执', (t) async {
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
    final platform = _PendingReleasePlatform();
    final messenger = t.binding.defaultBinaryMessenger;
    final host = EffectHost(platform, observeSystemEvents: false);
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
    await t.tap(find.text('更换密钥文件'));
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
      'keelune/platform',
      codec.encodeMethodCall(const MethodCall('windowWillClose')),
      (data) => reply = codec.decodeEnvelope(data!),
    );
    await t.idle();
    expect(api.released, [selected]);
    expect(reply, isNull, reason: '宿主必须等待未用引用的释放回执');
    expect(platform.releases, ['synthetic-key']);
    platform.receipt.complete();
    await closing;
    expect(reply, isTrue);
  });
}
