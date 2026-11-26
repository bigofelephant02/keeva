import 'package:flutter/services.dart';

import '../src/rust/api.dart' as frb;
import '../platform/safe_write_access.dart' show attachmentRetirementScope;
import 'editing_state.dart';

/// Raw authenticated metadata, bound to the complete requesting session.
/// BigInt keeps signed limits exact on native and web; null remains unset.
class VaultSettingsSnapshot {
  const VaultSettingsSnapshot._({
    required this.session,
    required this.revision,
    required this.name,
    required this.historyMaxItems,
    required this.historyMaxSize,
    required this.recycleBinEnabled,
    required this.recycleBinGroup,
  });
  final BridgeUnlockState session;
  final int revision;
  final String? name;
  final BigInt? historyMaxItems;
  final BigInt? historyMaxSize;
  final bool? recycleBinEnabled;
  final String? recycleBinGroup;

  bool matches(BridgeUnlockState current) =>
      session.host == current.host &&
      session.handle == current.handle &&
      session.epoch == current.epoch &&
      session.selection == current.selection;

  static VaultSettingsSnapshot? fromFrb(
    frb.BridgeVaultSettings value,
    BridgeUnlockState requested,
  ) {
    if (value.epoch != BigInt.from(requested.epoch) ||
        value.revision < BigInt.zero ||
        value.revision > BigInt.from(0x7fffffffffffffff)) {
      return null;
    }
    return VaultSettingsSnapshot._(
      session: requested,
      revision: value.revision.toInt(),
      name: value.name,
      historyMaxItems: value.historyMaxItems == null
          ? null
          : BigInt.parse(value.historyMaxItems.toString()),
      historyMaxSize: value.historyMaxSize == null
          ? null
          : BigInt.parse(value.historyMaxSize.toString()),
      recycleBinEnabled: value.recycleBinEnabled,
      recycleBinGroup: value.recycleBinGroup,
    );
  }
}

String vaultSettingsErrorMessage(frb.BridgeReadError error) => switch (error) {
  frb.BridgeReadError.invalidHandle ||
  frb.BridgeReadError.locked ||
  frb.BridgeReadError.staleEpoch => '密码库已锁定，请重新解锁',
  frb.BridgeReadError.conflict => '密码库已改变，请重新读取设置',
  frb.BridgeReadError.unsupportedFormat => '当前密码库格式不支持读取这些设置',
  frb.BridgeReadError.resourceLimit => '密码库设置超出可处理范围',
  _ => '无法读取密码库设置，请重新打开密码库',
};

Future<frb.BridgeVaultSettingsDecision> planVaultSettingsChange(
  VaultSettingsSnapshot snapshot,
  frb.BridgeVaultSettingsInput input,
) async {
  try {
    return await frb.planVaultSettingsChange(
      scope: attachmentRetirementScope(snapshot.session),
      revision: BigInt.from(snapshot.revision),
      input: input,
    );
  } on frb.BridgeReadError catch (error) {
    throw PlatformException(
      code: error.name,
      message: vaultSettingsErrorMessage(error),
    );
  } on UnimplementedError {
    rethrow;
  } catch (_) {
    throw PlatformException(
      code: 'bridge_unavailable',
      message: '无法读取密码库设置，请重新打开密码库',
    );
  }
}

/// No legacy MethodChannel fallback. The UI must also check its operation
/// generation before publishing and use matches() against the current session.
Future<VaultSettingsSnapshot> readVaultSettings(
  BridgeUnlockState session,
) async {
  final frb.BridgeVaultSettings typed;
  try {
    typed = await frb.queryVaultSettings(
      hostHandle: BigInt.from(session.host),
      sessionHandle: BigInt.from(session.handle),
      epoch: BigInt.from(session.epoch),
    );
  } on frb.BridgeReadError catch (error) {
    throw PlatformException(
      code: error.name,
      message: vaultSettingsErrorMessage(error),
    );
  } on UnimplementedError {
    rethrow;
  } catch (_) {
    throw PlatformException(
      code: 'bridge_unavailable',
      message: '无法读取密码库设置，请重新打开密码库',
    );
  }
  if (typed.epoch != BigInt.from(session.epoch)) {
    throw PlatformException(code: 'staleEpoch', message: '密码库已锁定，请重新解锁');
  }
  final result = VaultSettingsSnapshot.fromFrb(typed, session);
  if (result == null) {
    throw PlatformException(
      code: 'invalid_projection',
      message: '无法读取密码库设置，请重新打开密码库',
    );
  }
  return result;
}
