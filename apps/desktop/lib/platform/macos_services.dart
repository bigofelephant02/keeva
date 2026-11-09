import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart';

import '../application/action_registry.dart' show AppCommand;
import 'contracts.dart';
import 'core_runtime.dart';
import 'vault_creation_access.dart';

/// Compatibility adapter around the existing macOS capability bridge. Business
/// admission and recovery remain in Rust; this adapter validates transport only.
class MacosVaultLocations implements VaultSelectionAccess<VaultLocation> {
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
      // TODO: Register the selected-file capability on the host.
      throw UnimplementedError('Vault location platform method $method is not registered');
    }
  }

  PreparedVaultLocation _decodeCandidate(Object raw) {
    final location = VaultLocation.parse(raw);
    if (location == null) {
      throw const PlatformFailure('invalid', '打开结果无效，请重试');
    }
    return _candidate(location);
  }

  PreparedVaultLocation _candidate(VaultLocation location) =>
      _MacosPreparedVaultLocation(
        selection: location.selection,
        name: location.name,
        adapter: this,
      );

  @override
  Future<VaultLocation?> choose({String? currentSelection}) async {
    final raw = await call<Object>('open', {'selection': currentSelection});
    return raw == null ? null : _decodeCandidate(raw);
  }

  @override
  Future<VaultLocation> reopen(
    String id, {
    String? currentSelection,
  }) async {
    if (id.isEmpty) throw const PlatformFailure('invalid', '最近记录已失效，请重新选择密码库');
    final raw = await call<Object>('reopenLastOpened', {
      'selection': currentSelection,
      'id': id,
    });
    if (raw == null) throw const PlatformFailure('invalid', '最近记录已失效，请重新选择密码库');
    return _decodeCandidate(raw);
  }

  @override
  Future<void> remember(String selection) async {
    final saved = await call<Object>('rememberOpenedSelection', {'selection': selection});
    if (saved is! bool) {
      throw const PlatformFailure('invalid', '无法确认是否已记住本次打开的密码库。');
    }
    if (saved != true) {
      throw const PlatformFailure('stale', '未能记住本次打开的密码库。');
    }
  }

  @override
  Future<bool> release(String selection) async {
    final closed = await call<Object>('closeSelection', {'selection': selection});
    if (closed is! bool) throw const PlatformFailure('invalid', '无法确认文件授权是否已释放');
    return closed;
  }

  @override
  Future<String?> lastOpened() async {
    final raw = await call<Object>('lastOpenedVault');
    if (raw == null) return null;
    if (raw is! String || raw.isEmpty) {
      throw const PlatformFailure('invalid', '暂时无法读取上次打开的密码库');
    }
    return raw;
  }
}

class _MacosPreparedVaultLocation extends PreparedVaultLocation {
  const _MacosPreparedVaultLocation({
    required super.selection,
    required super.name,
    required this.adapter,
  });

  final MacosVaultLocations adapter;

  @override
  Future<void> adopt() async {
    final accepted = await adapter.call<Object>('adoptSelection', {'selection': selection});
    if (accepted == false) {
      throw const PlatformFailure('stale', '文件选择已失效，请重新打开密码库。');
    }
    if (accepted != true) {
      throw const PlatformFailure('invalid', '无法确认密码库是否已打开。');
    }
  }
}

class MacosVaultCreationAccess extends ChannelVaultCreationAccess {
  const MacosVaultCreationAccess(super.channel);

  @override
  Future<PreparedVaultLocation> activate({
    required int host,
    required int request,
    required int registration,
    required String attempt,
  }) async {
    final location = await super.activate(
      host: host,
      request: request,
      registration: registration,
      attempt: attempt,
    );
    return MacosVaultLocations(channel)._candidate(location);
  }
}

Future<QuickUnlockContext> readMacosQuickUnlockContext(
  MethodChannel channel,
  String selection,
) async {
  final Object? reply;
  try {
    reply = await channel.invokeMethod<Object>(
      'quickUnlockContext',
      {'selection': selection},
    );
  } on MissingPluginException {
    // TODO: Register biometric context when implementing quick unlock on a host.
    throw UnimplementedError('Quick unlock context is not registered for this host');
  }
  final raw = reply is Map ? reply : null;
  final host = raw?['host'], source = raw?['source'], available = raw?['available'];
  const maximum = 0x7fffffffffffffff;
  if (host is! int || host <= 0 || host > maximum ||
      source is! int || source <= 0 || source > maximum ||
      raw?['selection'] != selection || available is! bool) {
    throw PlatformException(code: 'quick_unlock_context_unconfirmed');
  }
  return (host: host, source: source, selection: selection, available: available);
}

TotpQrImages macosTotpQrImages(MethodChannel channel) {
  Future<String?> read(String method, {required bool cancellable}) async {
    final Object? payload;
    try {
      payload = await channel.invokeMethod<Object>(method);
    } on MissingPluginException {
      // TODO: Register QR image input when bringing up a new host.
      throw UnimplementedError('QR image input method $method is not registered');
    }
    if (payload == null && cancellable) return null;
    if (payload is! String || payload.isEmpty) throw PlatformException(code: 'qr_image');
    return payload;
  }

  return (
    select: () => read('selectTotpQrImage', cancellable: true),
    paste: () => read('pasteTotpQrImage', cancellable: false),
  );
}

class MacosCoreRuntime implements CoreRuntime {
  const MacosCoreRuntime(this.channel);

  final MethodChannel channel;

  @override
  Future<void> initialize() async {
    final Object? ready;
    try {
      ready = await channel.invokeMethod<Object>('initializeVaultHost');
    } on MissingPluginException {
      // TODO: Register the scoped Rust host initialization endpoint.
      throw UnimplementedError('macOS vault host initialization is not registered');
    }
    if (ready != true) throw PlatformException(code: 'unavailable');
    await initializeRustRuntime(ExternalLibrary.process(iKnowHowToUseIt: true));
  }
}

Future<void> openMacosPreferencesWindow(MethodChannel channel) async {
  final Object? opened;
  try {
    opened = await channel.invokeMethod<Object>('showSettingsWindow');
  } on MissingPluginException {
    // TODO: Register settings window presentation on hosts with a separate window.
    throw UnimplementedError('macOS settings window method is not registered');
  }
  if (opened != true) {
    throw PlatformException(code: 'window_unavailable', message: '无法打开应用设置，请重试。');
  }
}

Future<void> revokeMacosVaultSessions(MethodChannel channel) async {
  try {
    final revoked = await channel.invokeMethod<Object>('lock');
    if (revoked != true) {
      throw PlatformException(code: 'vault_revocation_unconfirmed');
    }
  } on MissingPluginException {
    // TODO: Register scoped vault session revocation on this host.
    throw UnimplementedError('macOS vault session revocation method is not registered');
  }
}

Future<void> requestMacosApplicationExit(MethodChannel channel) async {
  final Object? accepted;
  try {
    accepted = await channel.invokeMethod<Object>('requestQuit');
  } on MissingPluginException {
    // TODO: Register the AppKit application termination capability on this host.
    throw UnimplementedError('macOS application exit method is not registered');
  }
  if (accepted != true) {
    throw PlatformException(code: 'window_unavailable', message: '无法退出应用，请重试。');
  }
}

/// Adapts the AppKit title bar, menus and pointer state to the Flutter window.
class MacosWorkspaceWindow implements WorkspaceWindow {
  MacosWorkspaceWindow(this.channel);

  final MethodChannel channel;
  final _systemLocks = StreamController<Object?>.broadcast(sync: true);
  final _inputActivity = StreamController<WindowActivity>.broadcast(sync: true);
  Object? _eventRegistration;

  @override
  Stream<Object?> get systemLockEvents => _systemLocks.stream;

  @override
  Stream<WindowActivity> get inputActivity => _inputActivity.stream;

  Future<T?> _invokeWindow<T>(String method, [Object? arguments]) async {
    try {
      return await channel.invokeMethod<T>(method, arguments);
    } on MissingPluginException {
      // TODO: Register native window methods on hosts that expose them.
      throw UnimplementedError('Window platform method $method is not registered');
    }
  }

  @override
  Future<WorkspacePaneWidths?> readPaneWidths() async {
    final values = await _invokeWindow<Object>('windowPaneWidths');
    if (values == null) return null;
    if (values is! Map) throw PlatformException(code: 'window_preferences');
    final sidebar = values['sidebar'], entries = values['entries'];
    if (sidebar is! num ||
        entries is! num ||
        !sidebar.isFinite ||
        !entries.isFinite) {
      throw PlatformException(code: 'window_preferences');
    }
    return (sidebar: sidebar.toDouble(), entries: entries.toDouble());
  }

  @override
  Future<void> writePaneWidths(WorkspacePaneWidths widths) async {
    final saved = await _invokeWindow<bool>('setWindowPaneWidths', {
      'sidebar': widths.sidebar,
      'entries': widths.entries,
    });
    if (saved != true) throw PlatformException(code: 'window_preferences');
  }

  static const _commands = <String, AppCommand>{
    'undoRequested': AppCommand.undo,
    'redoRequested': AppCommand.redo,
    'findRequested': AppCommand.find,
    'newEntryRequested': AppCommand.newEntry,
    'entryEditRequested': AppCommand.entryEditSelection,
    'recycleSelectionRequested': AppCommand.recycleSelection,
    'openRequested': AppCommand.open,
    'newRequested': AppCommand.newVault,
    'settingsRequested': AppCommand.settings,
    'vaultSettingsRequested': AppCommand.vaultSettings,
    'toggleSidebarRequested': AppCommand.toggleSidebar,
    'lockRequested': AppCommand.lock,
  };
  static WindowCommandContext? _commandContext(Object? raw) {
    if (raw is! Map) return null;
    final selection = raw['selection'];
    final handle = raw['handle'], epoch = raw['epoch'];
    final stamp = raw['entryActionStamp'];
    if ((selection != null && selection is! String) ||
        (handle != null && handle is! int) ||
        (epoch != null && epoch is! int) ||
        (stamp != null && stamp is! int)) return null;
    return (
      selection: selection as String?,
      handle: handle as int?,
      epoch: epoch as int?,
      entryActionStamp: stamp as int?,
    );
  }

  @override
  Future<void> present(WorkspaceWindowPresentation state) async {
    final accepted = await _invokeWindow<Object>('interfaceState', {
      'selection': state.selection,
      'handle': state.session?.handle,
      'epoch': state.session?.epoch,
      'blocked': state.blocked,
      'documentEdited': state.documentEdited,
      'vaultName': state.vaultName,
      'commandAvailability': {
        for (final entry in _commands.entries)
          entry.key: state.commandAvailability.contains(entry.value),
      },
      'quickUnlock': state.quickUnlock,
      'entryActionStamp': state.entryActionStamp,
      'undoTitle': state.undoTitle,
      'redoTitle': state.redoTitle,
    });
    if (accepted != true) throw PlatformException(code: 'window_presentation_rejected');
  }

  @override
  void Function() handleEvents({
    void Function(WindowTextAction action, String clipboardContext)? onTextAction,
    void Function()? onClipboardContextChanged,
    Future<void> Function(AppCommand, WindowCommandContext?)? onCommand,
    void Function(String selection, bool preserveTransfer)? onSourceInvalidated,
    Future<bool> Function(bool conflictExit)? onCloseRequested,
    void Function(Object?)? onPreferencesChanged,
    bool Function(bool enabled, String presentation)? onQuickUnlockChange,
    void Function()? onQuickUnlockRefresh,
    Future<void> Function(String presentation)? onQuickUnlockCancel,
  }) {
    final registration = Object();
    _eventRegistration = registration;
    channel.setMethodCallHandler(
      (call) async {
        if (call.method == 'locked') {
          if (call.arguments == null) {
            _systemLocks.add(null);
          } else {
            _systemLocks.addError(PlatformException(code: 'invalid_system_lock_event'));
          }
          return null;
        }
        if (call.method == 'lockRevocationFailed') {
          _systemLocks.addError(PlatformException(code: 'vault_revocation_unconfirmed'));
          return null;
        }
        if (call.method == 'sourceInvalidated') {
          final payload = call.arguments;
          final selection = payload is Map ? payload['selection'] : null;
          final preserveTransfer = payload is Map ? payload['preserveTransfer'] : null;
          if (selection is! String || selection.isEmpty || preserveTransfer is! bool) {
            throw PlatformException(code: 'invalid_vault_selection');
          }
          onSourceInvalidated?.call(selection, preserveTransfer);
          return null;
        }
        if (call.method == 'requestClose') {
          if (onCloseRequested == null) {
            // TODO: Register the shared close handler when composing the window.
            throw UnimplementedError('Window close handler is not registered');
          }
          final conflictExit = call.arguments;
          if (conflictExit is! bool) {
            throw PlatformException(code: 'invalid_window_close_request');
          }
          return onCloseRequested(conflictExit);
        }
        if (call.method == 'preferencesChanged') {
          onPreferencesChanged?.call(call.arguments);
          return null;
        }
        if (call.method == 'windowActivity') {
          final raw = call.arguments;
          if (raw is Map) {
            final selection = raw['selection'];
            final handle = raw['handle'], epoch = raw['epoch'];
            if (selection is String && selection.isNotEmpty &&
                handle is int && handle > 0 && epoch is int && epoch > 0) {
              _inputActivity.add((selection: selection, handle: handle, epoch: epoch));
            }
          }
          return null;
        }
        if (call.method == 'quickUnlockRefreshRequested') {
          onQuickUnlockRefresh?.call();
          return null;
        }
        if (call.method == 'quickUnlockRequested' ||
            call.method == 'quickUnlockCancelRequested') {
          final raw = call.arguments;
          final presentation = raw is Map ? raw['presentation'] : null;
          final validPresentation = presentation is String &&
              presentation.isNotEmpty && presentation.length <= 128;
          if (call.method == 'quickUnlockCancelRequested') {
            if (raw is Map && raw.length == 1 && validPresentation) {
              await onQuickUnlockCancel?.call(presentation as String);
            }
            return null;
          }
          final action = raw is Map ? raw['action'] : null;
          if (raw is! Map || raw.length != 2 || !validPresentation ||
              (action != 'enable' && action != 'disable')) return false;
          return onQuickUnlockChange?.call(action == 'enable', presentation as String) ?? false;
        }
        final command = _commands[call.method];
        if (command != null && onCommand != null) {
          await onCommand(command, _commandContext(call.arguments));
          return null;
        }
        if (call.method == 'clipboardContextChanged') {
          onClipboardContextChanged?.call();
          return null;
        }
        if (call.method == 'editingCommand') {
          final raw = call.arguments;
          final context = raw is Map ? raw['context'] : null;
          final action = switch (raw is Map ? raw['action'] : null) {
            'copy' => WindowTextAction.copy,
            'cut' => WindowTextAction.cut,
            'selectAll' => WindowTextAction.selectAll,
            _ => null,
          };
          if (context is String && context.isNotEmpty && action != null) {
            onTextAction?.call(action, context);
          }
          return null;
        }
        throw MissingPluginException('Window event ${call.method} is unavailable');
      },
    );
    return () {
      if (!identical(_eventRegistration, registration)) return;
      _eventRegistration = null;
      channel.setMethodCallHandler(null);
    };
  }
}
