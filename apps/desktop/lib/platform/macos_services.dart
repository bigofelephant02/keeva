import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart';

import '../bridge/open_result.dart';
import 'contracts.dart';
import 'core_runtime.dart';

/// Compatibility adapter around the existing macOS capability bridge. Business
/// admission and recovery remain in Rust; this adapter validates transport only.
class MacosVaultLocations implements VaultLocations {
  const MacosVaultLocations(this.channel);
  final MethodChannel channel;
  Future<T?> call<T>(String method, [Object? arguments]) async {
    try {
      return await channel.invokeMethod<T>(method, arguments);
    } on PlatformException catch (e) {
      throw PlatformFailure(
        e.code,
        e.message ?? '无法完成操作，请重试',
        details: e.details,
      );
    } on MissingPluginException {
      throw const PlatformFailure('unsupported', '当前平台暂不支持此操作');
    }
  }

  VaultLocation decode(Object raw) {
    final result = BridgeOpenResult.parse(raw);
    if (result == null || result.selection.isEmpty || result.name.isEmpty) {
      throw const PlatformFailure('invalid', '打开结果无效，请重试');
    }
    return VaultLocation(
      selection: result.selection,
      name: result.name,
      recovery: result.recovery,
      readOnlyNotice: result.readOnlyNotice,
    );
  }

  @override
  Future<VaultLocation?> choose({required String? currentSelection}) async {
    final raw = await call<Object>('open', {'selection': currentSelection});
    return raw == null ? null : decode(raw);
  }

  @override
  Future<VaultLocation> reopen(
    String id, {
    required String? currentSelection,
  }) async {
    if (id.isEmpty) throw const PlatformFailure('invalid', '最近记录已失效，请重新选择密码库');
    final raw = await call<Object>('openRecent', {
      'selection': currentSelection,
      'id': id,
    });
    if (raw == null) throw const PlatformFailure('invalid', '最近记录已失效，请重新选择密码库');
    return decode(raw);
  }

  @override
  Future<VaultLocation> reload(String selection) async {
    final raw = await call<Object>('reload', {'selection': selection});
    if (raw == null) {
      throw const PlatformFailure('invalid', '重新打开结果无效，请重试');
    }
    return decode(raw);
  }

  @override
  Future<VaultLocation?> selectRecovery(
    String id, {
    required String? currentSelection,
  }) async {
    final raw = await call<Object>('selectRecoveryLocation', {
      'selection': currentSelection,
      'id': id,
    });
    if (raw == null) return null;
    if (raw is Map &&
        raw['selection'] is String && (raw['selection'] as String).isNotEmpty &&
        raw['name'] is String && (raw['name'] as String).isNotEmpty) {
      return VaultLocation(
        selection: raw['selection'] as String,
        name: raw['name'] as String,
        // A selected recovery source still requires Rust authentication.
        recovery: 4,
      );
    }
    throw const PlatformFailure('invalid', '恢复位置无效，请重新选择');
  }

  @override
  Future<bool> close(String selection) async =>
      await call<bool>('closeSelection', {'selection': selection}) == true;
  @override
  Future<List<RecentLocation>> recent() async {
    final raw = await call<Object>('recentVaults');
    if (raw is! List || raw.length > 10)
      throw const PlatformFailure('invalid', '暂时无法读取最近记录');
    final result = <RecentLocation>[];
    final ids = <String>{};
    for (final value in raw) {
      if (value is! Map ||
          value['id'] is! String ||
          value['name'] is! String ||
          (value['id'] as String).isEmpty ||
          !ids.add(value['id'] as String)) {
        throw const PlatformFailure('invalid', '暂时无法读取最近记录');
      }
      result.add(
        RecentLocation(
          id: value['id'] as String,
          name: value['name'] as String,
        ),
      );
    }
    return List.unmodifiable(result);
  }

  @override
  Future<bool> forgetRecent(String id) async {
    return await call<bool>('forgetRecentVault', {'id': id}) ?? false;
  }

  @override
  Future<void> clearRecent() async {
    await call<Object>('clearRecentVaults');
  }
}

class MacosCoreRuntime implements CoreRuntime {
  @override
  Future<void> initialize() => initializeRustRuntime(
    ExternalLibrary.process(iKnowHowToUseIt: true),
  );
}

/// Adapts the AppKit title bar, menus and pointer state to the Flutter window.
class MacosWorkspaceWindow implements WorkspaceWindow {
  MacosWorkspaceWindow(this.channel);

  final MethodChannel channel;
  final _systemLocks = StreamController<Object?>.broadcast(sync: true);

  @override
  Stream<Object?> get systemLockEvents => _systemLocks.stream;

  @override
  Future<WorkspacePaneWidths?> readPaneWidths() async {
    final values = await channel.invokeMapMethod<String, Object?>(
      'windowPaneWidths',
    );
    final sidebar = values?['sidebar'], entries = values?['entries'];
    if (sidebar is! num ||
        entries is! num ||
        !sidebar.isFinite ||
        !entries.isFinite) return null;
    return (sidebar: sidebar.toDouble(), entries: entries.toDouble());
  }

  @override
  Future<void> writePaneWidths(WorkspacePaneWidths widths) async {
    await channel.invokeMethod<bool>('setWindowPaneWidths', {
      'sidebar': widths.sidebar,
      'entries': widths.entries,
    });
  }

  @override
  Future<void> revokeSession() => channel.invokeMethod<void>('lock');

  @override
  Future<void> present(Map<String, Object?> state) =>
      channel.invokeMethod<void>('interfaceState', state);

  @override
  void handleEvents(Future<Object?> Function(String, Object?)? handler) {
    channel.setMethodCallHandler(
      handler == null ? null : (call) async {
        if (call.method == 'locked') {
          _systemLocks.add(null);
          return null;
        }
        return handler(call.method, call.arguments);
      },
    );
  }
}
