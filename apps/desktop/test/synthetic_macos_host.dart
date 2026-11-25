import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keeplune/platform/composition.dart';
import 'package:keeplune/platform/contracts.dart';
import 'package:keeplune/platform/preference_storage.dart';
import 'package:keeplune/platform/rust_workspace_metadata.dart';
import 'package:keeplune/platform/secure_input_access.dart';
import 'package:keeplune/bridge/editing_state.dart';
import 'package:keeplune/bridge/entry_page.dart';
import 'package:keeplune/bridge/local_entry_metadata.dart';
import 'package:keeplune/application/vault_navigation_location.dart';
import 'package:keeplune/application/entry_order.dart';
import 'package:keeplune/platform/vault_navigation_store.dart';

import 'synthetic_recent_history.dart';

const coreChannel = MethodChannel('dev.keeplune/core');
const _systemLockChannel = MethodChannel('dev.keeplune/session-lock');

void stubSyntheticSystemLockSubscription() {
  TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .setMockMethodCallHandler(_systemLockChannel, (call) async {
        if (call.method == 'listen' || call.method == 'cancel') return null;
        throw MissingPluginException(call.method);
      });
}

Future<void> sendSyntheticSystemLock({bool confirmed = true}) async {
  const codec = StandardMethodCodec();
  await TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
      .handlePlatformMessage(
        _systemLockChannel.name,
        confirmed
            ? codec.encodeSuccessEnvelope(null)
            : codec.encodeErrorEnvelope(code: 'vault_revocation_unconfirmed'),
        (_) {},
      );
}

/// Exercises macOS channel adapters in widget tests without native views or menus.
PlatformServices syntheticMacosHost({bool nativeInputs = false}) {
  stubSyntheticSystemLockSubscription();
  final host = createPlatformServices(TargetPlatform.macOS);
  return PlatformServices(
    vaultFiles: host.vaultFiles,
    recentHistory: SyntheticRecentHistory(() async {
      final raw = await coreChannel.invokeMethod<List<Object?>>('syntheticRecentFiles');
      if (raw != null) return decodeLegacyVaultReferences(raw);
      try {
        final id = await coreChannel.invokeMethod<String>('syntheticLastOpened');
        return id == null ? [] : [syntheticFileReference(id, 'synthetic.kdbx')];
      } on PlatformException catch (error) {
        throw PlatformFailure(error.code, error.message ?? '暂时无法读取上次打开的密码库。');
      }
    }, onRemember: (id) async {
      await coreChannel.invokeMethod<Object>('syntheticRemember', {'selection': id});
    }),
    runtime: host.runtime,
    vaultUnlockAccess: host.vaultUnlockAccess,
    editingAuthorizationAccess: host.editingAuthorizationAccess,
    recoveryReadAccess: host.recoveryReadAccess,
    recoveryCleanupAccess: host.recoveryCleanupAccess,
    readQuickUnlockContext: host.readQuickUnlockContext,
    clipboard: host.clipboard,
    websiteLauncher: host.websiteLauncher,
    totpQrImages: host.totpQrImages,
    totpQrDropTarget: host.totpQrDropTarget,
    preferences: const ChannelPreferenceReader(coreChannel),
    settingsPresentation: host.settingsPresentation,
    safeWriteAccess: host.safeWriteAccess,
    attachmentExportAccess: host.attachmentExportAccess,
    vaultCreationAccess: host.vaultCreationAccess,
    entryMetadataStore: const SyntheticWorkspaceMetadata(),
    vaultNavigationStore: const SyntheticWorkspaceMetadata(),
    secureInput: nativeInputs ? host.secureInput : const SyntheticSecureInput(),
    systemLockEvents: host.systemLockEvents,
    paneWidthStorage: SyntheticPaneWidths(),
    workspaceWindow: host.workspaceWindow,
    settingsWindowRequests: host.settingsWindowRequests,
    applicationExit: host.applicationExit,
    revokeVaultSessions: host.revokeVaultSessions,
    useMetaForShortcuts: host.useMetaForShortcuts,
  );
}

/// Widget fixtures supply storage explicitly; OS directory acquisition and
/// Rust migration have their own adapter/Core tests.
class SyntheticPaneWidths implements WorkspacePaneWidthStorage {
  WorkspacePaneWidths? value;
  @override
  Future<WorkspacePaneWidths?> readPaneWidths() async => value;
  @override
  Future<void> writePaneWidths(WorkspacePaneWidths widths) async { value = widths; }
}

/// Keeps widget tests independent of a native platform view.
class SyntheticSecureInput implements SecureInputAccess {
  const SyntheticSecureInput();

  @override
  Widget concealedField(TextField field, {required String label}) =>
      Builder(builder: (context) {
        var hasLabel = field.decoration?.label != null || field.decoration?.labelText != null;
        if (!hasLabel) {
          context.visitAncestorElements((element) {
            final ancestor = element.widget;
            if (ancestor is Semantics && ancestor.properties.label == label) {
              hasLabel = true;
              return false;
            }
            return true;
          });
        }
        return hasLabel ? field : Semantics(label: label, child: field);
      });

  @override
  bool hasFocus(BuildContext context) => false;
}


class SyntheticWorkspaceMetadata implements EntryMetadataStore, VaultNavigationStore {
  const SyntheticWorkspaceMetadata();

  Map<String, Object> _scope(BridgeUnlockState session) => {
    'host': session.host,
    'handle': session.handle,
    'epoch': session.epoch,
    'selection': session.selection,
  };

  Future<EntryMetadata> _favorites(String method, Map<String, Object> scope) async {
    final value = await coreChannel.invokeMapMethod<String, Object>(method, scope);
    return EntryMetadata(value?['version'] as int? ?? 0,
        (value?['favorites'] as List?)?.cast<String>() ?? const []);
  }

  @override
  Future<EntryMetadata> read(BridgeUnlockState session) =>
      _favorites('entryMetadata', _scope(session));

  @override
  Future<EntryMetadata> toggle(BridgeUnlockState session, String id) =>
      _favorites('syntheticToggleFavorite', {..._scope(session), 'id': id});

  @override
  Future<BridgeEntryPage> favoriteEntries(
    BridgeUnlockState session,
    int offset, {
    required String query,
    required EntryOrder order,
    required bool descending,
  }) => RustWorkspaceMetadata(() async => 'synthetic', legacy: coreChannel)
      .favoriteEntries(session, offset, query: query, order: order, descending: descending);

  static VaultNavigationLocation? _decodeLocation(Object? raw) {
    if (raw is! Map) return null;
    final section = VaultNavigationSection.values
        .where((section) => section.name == raw['section'])
        .firstOrNull;
    if (section == null) return null;
    final group = raw['group'];
    if (section == VaultNavigationSection.group &&
        (group is! String || group.isEmpty || group.length > 128))
      return null;
    return VaultNavigationLocation(
      section,
      group: section == VaultNavigationSection.group ? group as String : null,
    );
  }

  Future<VaultNavigationLocation?> _readLocation(BridgeUnlockState session) async =>
      _decodeLocation(await coreChannel.invokeMethod<Object>(
        'navigationLocation', _scope(session),
      ));

  @override
  Future<VaultNavigationLocation?> restoreLocation(
    BridgeUnlockState session,
    Future<bool> Function(VaultNavigationLocation) prepare,
  ) async {
    final candidate = await _readLocation(session);
    if (candidate == null || !await prepare(candidate)) return null;
    final current = await _readLocation(session);
    return current?.section == candidate.section && current?.group == candidate.group
        ? current
        : null;
  }

  @override
  Future<void> writeLocation(BridgeUnlockState session, VaultNavigationLocation location) async {
    await coreChannel.invokeMethod<Object>('rememberNavigation', {
      ..._scope(session),
      'location': {
        'section': location.section.name,
        if (location.group != null) 'group': location.group,
      },
    });
  }
}
