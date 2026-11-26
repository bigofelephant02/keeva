import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_rust_bridge/flutter_rust_bridge_for_generated.dart';

import '../application/action_registry.dart'
    show AppCommand, windowlessCommands;
import 'contracts.dart';
import '../src/rust/api.dart' as core;
import '../application/picker_prompts.dart';
import 'core_runtime.dart';

/// Compatibility adapter around the existing macOS capability bridge. Business
/// admission and recovery remain in Rust; this adapter validates transport only.
class MacosVaultLocations
    implements VaultSelectionAccess<VaultLocation>, VaultFileReferenceAccess {
  const MacosVaultLocations(this.channel);
  final MethodChannel channel;
  Future<T?> _call<T>(String method, [Object? arguments]) async {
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
      throw UnimplementedError(
        'Vault location platform method $method is not registered',
      );
    }
  }

  PreparedVaultLocation _decodeCandidate(Object raw) {
    final location = VaultLocation.parse(raw);
    if (location == null) {
      throw const PlatformFailure('invalid', '打开结果无效，请重试');
    }
    return prepareCandidate(location);
  }

  PreparedVaultLocation prepareCandidate(VaultLocation location) =>
      _MacosPreparedVaultLocation(
        selection: location.selection,
        name: location.name,
        adapter: this,
      );

  @override
  Future<VaultLocation?> choose({String? currentSelection}) async {
    final raw = await _call<Object>('open', {
      'selection': currentSelection,
      'prompt': PickerPrompts.openVault,
    });
    return raw == null ? null : _decodeCandidate(raw);
  }

  @override
  Future<VaultLocation> reopen(
    String reference, {
    String? currentSelection,
  }) async {
    final raw = await _call<Object>('reopenFileReference', {
      'selection': currentSelection,
      'reference': reference,
    });
    if (raw == null) throw const PlatformFailure.reselectVault();
    return _decodeCandidate(raw);
  }

  @override
  Future<VaultFileReference> retainFileReference(
    String selection, {
    String? expectedReference,
  }) async {
    final raw = await _call<Object>('retainFileReference', {
      'selection': selection,
      'reference': expectedReference,
    });
    final file = decodeVaultFileReference(raw);
    String? format;
    if (raw case {'host': final int host, 'source': final int source}) {
      try {
        format = await core.vaultSourceFormat(
          hostHandle: BigInt.from(host),
          sourceHandle: BigInt.from(source),
        );
      } on core.BridgeReadError {
        // An unavailable snapshot cannot supply historical format metadata.
      }
    }
    return (
      reference: file.reference,
      filename: file.filename,
      directory: file.directory,
      readOnly: file.readOnly,
      title: file.title,
      format: format,
    );
  }

  Future<core.BridgeRecentSource> identifyRecentSource(String selection) async {
    final raw = await _call<Object>('identifyFileReference', {
      'selection': selection,
    });
    if (raw
        case {
          'reference': final String reference,
          'host': final int host,
          'source': final int source,
        }
        when reference.isNotEmpty && host > 0 && source > 0) {
      return core.BridgeRecentSource(
        host: BigInt.from(host),
        source: BigInt.from(source),
        reference: reference,
      );
    }
    throw const PlatformFailure.reselectVault();
  }

  Future<void> releaseFileReference(String reference) async =>
      confirmSelectionRelease(
        await _call<Object>('releaseFileReference', {'reference': reference}),
      );

  @override
  Future<List<VaultFileReference>> legacyFileReferences() async =>
      decodeLegacyVaultReferences(await _call<Object>('legacyFileReferences'));

  @override
  Future<void> release(String selection) async => confirmSelectionRelease(
    await _call<Object>('closeSelection', {'selection': selection}),
  );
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
    final accepted = await adapter._call<Object>('adoptSelection', {
      'selection': selection,
    });
    if (accepted == false) {
      throw const PlatformFailure('stale', '文件选择已失效，请重新打开密码库。');
    }
    if (accepted != true) {
      throw const PlatformFailure('invalid', '无法确认密码库是否已打开。');
    }
  }
}

Future<QuickUnlockContext> readMacosQuickUnlockContext(
  MethodChannel channel,
  String selection,
) async {
  final Object? reply;
  try {
    reply = await channel.invokeMethod<Object>('quickUnlockContext', {
      'selection': selection,
    });
  } on MissingPluginException {
    // TODO: Register biometric context when implementing quick unlock on a host.
    throw UnimplementedError(
      'Quick unlock context is not registered for this host',
    );
  }
  final raw = reply is Map ? reply : null;
  final host = raw?['host'],
      source = raw?['source'],
      available = raw?['available'];
  const maximum = 0x7fffffffffffffff;
  if (host is! int ||
      host <= 0 ||
      host > maximum ||
      source is! int ||
      source <= 0 ||
      source > maximum ||
      raw?['selection'] != selection ||
      available is! bool) {
    throw PlatformException(code: 'quick_unlock_context_unconfirmed');
  }
  return (
    host: host,
    source: source,
    selection: selection,
    available: available,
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
      throw UnimplementedError(
        'macOS vault host initialization is not registered',
      );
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
    throw PlatformException(
      code: 'window_unavailable',
      message: '无法打开应用设置，请重试。',
    );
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
    throw UnimplementedError(
      'macOS vault session revocation method is not registered',
    );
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
typedef MacosWorkspaceWindow = ChannelWorkspaceWindow;

class ChannelWorkspaceWindow
    implements WorkspaceWindow, SettingsWindowRequests {
  ChannelWorkspaceWindow(this.channel);

  final MethodChannel channel;
  final _inputActivity = StreamController<WindowActivity>.broadcast(sync: true);
  Object? _eventRegistration;
  ({
    Future<Map<String, dynamic>> Function(WindowPreferenceSave) savePreferences,
    bool Function(bool, String) changeQuickUnlock,
    void Function() refreshQuickUnlock,
  })?
  _settingsRequests;
  Object? _settingsRegistration;

  @override
  void Function() handleRequests({
    required Future<Map<String, dynamic>> Function(WindowPreferenceSave)
    savePreferences,
    required bool Function(bool enabled, String presentation) changeQuickUnlock,
    required void Function() refreshQuickUnlock,
  }) {
    final registration = Object();
    _settingsRegistration = registration;
    _settingsRequests = (
      savePreferences: savePreferences,
      changeQuickUnlock: changeQuickUnlock,
      refreshQuickUnlock: refreshQuickUnlock,
    );
    return () {
      if (!identical(_settingsRegistration, registration)) return;
      _settingsRegistration = null;
      _settingsRequests = null;
    };
  }

  @override
  Stream<WindowActivity> get inputActivity => _inputActivity.stream;

  @override
  Future<bool> retireSourceForClose() async =>
      await _invokeWindow<bool>('retireWindowSource') == true;

  Future<T?> _invokeWindow<T>(String method, [Object? arguments]) async {
    try {
      return await channel.invokeMethod<T>(method, arguments);
    } on MissingPluginException {
      // TODO: Register native window methods on hosts that expose them.
      throw UnimplementedError(
        'Window platform method $method is not registered',
      );
    }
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
    if (raw is! Map ||
        !raw.containsKey('selection') ||
        !raw.containsKey('handle') ||
        !raw.containsKey('epoch')) {
      return null;
    }
    final selection = raw['selection'];
    final handle = raw['handle'], epoch = raw['epoch'];
    final stamp = raw['entryActionStamp'];
    if ((selection != null && (selection is! String || selection.isEmpty)) ||
        (handle == null) != (epoch == null) ||
        (handle != null && (handle is! int || handle <= 0)) ||
        (epoch != null && (epoch is! int || epoch <= 0)) ||
        (stamp != null && (stamp is! int || stamp < 0 || handle == null))) {
      return null;
    }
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
      // UI rule: while blocked before the session reaches Flutter, only the
      // lock command may stay available so revocation remains reachable.
      'revocationOnly': state.blocked && state.session == null,
      'documentEdited': state.documentEdited,
      'vaultName': state.vaultName,
      'commandAvailability': {
        for (final entry in _commands.entries)
          entry.key: state.commandAvailability.contains(entry.value),
      },
      'windowlessCommands': [
        for (final entry in _commands.entries)
          if (windowlessCommands.contains(entry.value)) entry.key,
      ],
      'quickUnlock': state.quickUnlock.toMap(),
      'entryActionStamp': state.entryActionStamp,
      'undoTitle': state.undoTitle,
      'redoTitle': state.redoTitle,
    });
    if (accepted != true)
      throw PlatformException(code: 'window_presentation_rejected');
  }

  @override
  void Function() handleEvents({
    void Function(WindowTextAction action, String clipboardContext)?
    onTextAction,
    void Function()? onClipboardContextChanged,
    Future<void> Function(AppCommand, WindowCommandContext?)? onCommand,
    void Function(String selection, bool preserveTransfer)? onSourceInvalidated,
    Future<bool> Function(bool conflictExit, WindowCommandContext context)?
    onCloseRequested,
  }) {
    final registration = Object();
    _eventRegistration = registration;
    channel.setMethodCallHandler((call) async {
      if (call.method == 'sourceInvalidated') {
        final payload = call.arguments;
        final selection = payload is Map ? payload['selection'] : null;
        final preserveTransfer = payload is Map
            ? payload['preserveTransfer']
            : null;
        if (selection is! String ||
            selection.isEmpty ||
            preserveTransfer is! bool) {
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
        final raw = call.arguments;
        final conflictExit = raw is Map ? raw['conflictExit'] : null;
        final context = _commandContext(raw);
        if (conflictExit is! bool || context == null) return false;
        return onCloseRequested(conflictExit, context);
      }
      if (call.method == 'saveApplicationPreferences') {
        final onSavePreferences = _settingsRequests?.savePreferences;
        if (onSavePreferences == null) {
          // TODO: Supply the common preference handler when composing this window.
          throw UnimplementedError(
            'Application preferences handler is not registered',
          );
        }
        final raw = call.arguments;
        final preferences = raw is Map ? raw['preferences'] : null;
        final presentation = raw is Map ? raw['presentation'] : null;
        final operation = raw is Map ? raw['operation'] : null;
        if (preferences is! Map ||
            preferences.keys.any((key) => key is! String) ||
            presentation is! String ||
            operation is! String) {
          throw PlatformException(code: 'preferences');
        }
        return onSavePreferences((
          preferences: Map<String, dynamic>.from(preferences),
          presentation: presentation,
          operation: operation,
        ));
      }
      if (call.method == 'windowActivity') {
        final raw = call.arguments;
        if (raw is Map) {
          final selection = raw['selection'];
          final handle = raw['handle'], epoch = raw['epoch'];
          if (selection is String &&
              selection.isNotEmpty &&
              handle is int &&
              handle > 0 &&
              epoch is int &&
              epoch > 0) {
            _inputActivity.add((
              selection: selection,
              handle: handle,
              epoch: epoch,
            ));
          }
        }
        return null;
      }
      if (call.method == 'quickUnlockRefreshRequested') {
        _settingsRequests?.refreshQuickUnlock();
        return null;
      }
      if (call.method == 'quickUnlockRequested') {
        final raw = call.arguments;
        final presentation = raw is Map ? raw['presentation'] : null;
        final validPresentation =
            presentation is String &&
            presentation.isNotEmpty &&
            presentation.length <= 128;
        final action = raw is Map ? raw['action'] : null;
        if (raw is! Map ||
            raw.length != 2 ||
            !validPresentation ||
            (action != 'enable' && action != 'disable'))
          return false;
        return _settingsRequests?.changeQuickUnlock(
              action == 'enable',
              presentation,
            ) ??
            false;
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
      throw MissingPluginException(
        'Window event ${call.method} is unavailable',
      );
    });
    return () {
      if (!identical(_eventRegistration, registration)) return;
      _eventRegistration = null;
      channel.setMethodCallHandler(null);
    };
  }
}
