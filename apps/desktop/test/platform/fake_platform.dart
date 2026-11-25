import 'package:keeplune/platform/capabilities.dart';

/// In-memory platform implementing only the capability list. It holds system
/// handles (opaque ints) and nothing else, so any flow that runs on it proves
/// a new platform needs capabilities, not a copy of the flow.
class FakePlatform implements PlatformCapabilities {
  FakePlatform({Map<String, List<int>>? files}) : files = files ?? {};

  /// path -> bytes; stands in for the file system.
  final Map<String, List<int>> files;
  final Map<String, List<int>> keychain = {};
  final Map<int, String> references = {};
  final Map<int, String> access = {};
  final List<String> openedUrls = [];
  final List<Capability> calls = [];
  Object? clipboard;
  int? _clipboardToken;
  int _next = 1;

  /// Scripted user answers for pickers and authentication.
  String? nextPick;
  bool authenticates = true;

  int get openHandles => access.length + references.length;

  @override
  Future<CapabilityOutcome> invoke(Capability capability, Map<String, Object?> args) async {
    calls.add(capability);
    int handle() => args['handle'] as int;
    switch (capability) {
      case Capability.pickOpenFile:
      case Capability.pickSaveFile:
      case Capability.pickDirectory:
        final pick = nextPick;
        nextPick = null;
        return pick == null ? const CapabilityCancelled() : CapabilityOk({'path': pick});
      case Capability.createReference:
        final id = _next++;
        references[id] = args['path'] as String;
        return CapabilityOk({'handle': id, 'reference': 'ref:${args['path']}'});
      case Capability.resolveReference:
        final raw = args['reference'] as String;
        if (!raw.startsWith('ref:')) return const CapabilityFailed('invalid_reference');
        final id = _next++;
        references[id] = raw.substring(4);
        return CapabilityOk({'handle': id});
      case Capability.releaseReference:
        return references.remove(handle()) == null
            ? const CapabilityFailed('invalid_handle')
            : const CapabilityOk();
      case Capability.beginAccess:
        final path = references[args['reference']] ?? args['path'] as String?;
        if (path == null) return const CapabilityFailed('invalid_handle');
        final id = _next++;
        access[id] = path;
        return CapabilityOk({'handle': id});
      case Capability.endAccess:
        return access.remove(handle()) == null
            ? const CapabilityFailed('invalid_handle')
            : const CapabilityOk();
      case Capability.openFd:
        final path = access[handle()];
        if (path == null) return const CapabilityFailed('invalid_handle');
        final bytes = files[path];
        if (bytes == null && args['mode'] == 'read') return const CapabilityFailed('not_found');
        return CapabilityOk({'bytes': bytes ?? const <int>[]});
      case Capability.atomicReplace:
        final path = access[handle()];
        if (path == null) return const CapabilityFailed('invalid_handle');
        files[path] = List<int>.from(args['bytes'] as List);
        return const CapabilityOk();
      case Capability.fileIdentity:
        final path = access[handle()];
        if (path == null) return const CapabilityFailed('invalid_handle');
        return CapabilityOk({'device': 1, 'inode': path.hashCode, 'size': files[path]?.length ?? 0});
      case Capability.keychainPut:
        keychain[args['account'] as String] = List<int>.from(args['secret'] as List);
        return const CapabilityOk();
      case Capability.keychainGet:
        final stored = keychain[args['account']];
        return stored == null ? const CapabilityFailed('not_found') : CapabilityOk({'value': stored});
      case Capability.keychainDelete:
        keychain.remove(args['account']);
        return const CapabilityOk();
      case Capability.authenticateUser:
        return authenticates ? const CapabilityOk() : const CapabilityCancelled();
      case Capability.clipboardWrite:
        clipboard = args['text'];
        _clipboardToken = _next++;
        return CapabilityOk({'token': _clipboardToken});
      case Capability.clipboardClearIfToken:
        if (_clipboardToken != args['token']) return CapabilityOk({'cleared': false});
        clipboard = null;
        _clipboardToken = null;
        return CapabilityOk({'cleared': true});
      case Capability.clipboardReadImage:
        return clipboard is List ? CapabilityOk({'image': clipboard}) : const CapabilityFailed('no_image');
      case Capability.decodeQrCode:
        return const CapabilityFailed('unreadable');
      case Capability.secureFieldFocus:
      case Capability.secureFieldBlur:
      case Capability.secureFieldReplace:
      case Capability.menuUpdate:
      case Capability.quit:
        return const CapabilityOk();
      case Capability.openUrl:
        openedUrls.add(args['url'] as String);
        return const CapabilityOk();
      case Capability.localSocket:
      case Capability.verifyPeerSignature:
        // TODO: model IPC when phase 5 migrates ChromeAutofill.
        return const CapabilityUnimplemented();
    }
  }
}
