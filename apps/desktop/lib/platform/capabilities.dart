import 'dart:async';

import 'package:flutter/services.dart';

/// Atomic OS capabilities (architecture-boundaries.md "能力清单").
/// Names, arguments and results use system nouns only. Implementations hold
/// system handles, never business state, and report facts unchanged.
enum Capability {
  pickOpenFile,
  pickSaveFile,
  pickDirectory,
  createReference,
  resolveReference,
  releaseReference,
  beginAccess,
  endAccess,
  openFd,
  atomicReplace,
  fileIdentity,
  keychainPut,
  keychainGet,
  keychainDelete,
  authenticateUser,
  clipboardWrite,
  clipboardClearIfToken,
  secureFieldFocus,
  secureFieldBlur,
  secureFieldReplace,
  menuUpdate,
  quit,
  openUrl,
  localSocket,
  verifyPeerSignature;

  static Capability? parse(String name) {
    for (final c in values) {
      if (c.name == name) return c;
    }
    return null;
  }
}

/// Raw outcome: a fact, a user cancel, or a structured error code.
sealed class CapabilityOutcome {
  const CapabilityOutcome();
  Map<String, Object?> toJson();
}

final class CapabilityOk extends CapabilityOutcome {
  const CapabilityOk([this.value]);
  final Object? value;
  @override
  Map<String, Object?> toJson() => {'kind': 'ok', 'value': value};
}

final class CapabilityCancelled extends CapabilityOutcome {
  const CapabilityCancelled();
  @override
  Map<String, Object?> toJson() => {'kind': 'cancelled'};
}

final class CapabilityFailed extends CapabilityOutcome {
  const CapabilityFailed(this.code);
  final String code;
  @override
  Map<String, Object?> toJson() => {'kind': 'failed', 'code': code};
}

/// Missing on this platform: explicit failure, never a substitute flow.
final class CapabilityUnimplemented extends CapabilityOutcome {
  const CapabilityUnimplemented();
  @override
  Map<String, Object?> toJson() => {'kind': 'unimplemented'};
}

/// One method per atomic capability; args are the effect's JSON args.
abstract interface class PlatformCapabilities {
  Future<CapabilityOutcome> invoke(
    Capability capability,
    Map<String, Object?> args,
  );
}

/// macOS: one channel, method named after the capability. Unregistered
/// methods are reported as unimplemented. TODO: register each capability on
/// the host as phases 2–5 migrate their callers.
class MacosCapabilities implements PlatformCapabilities {
  const MacosCapabilities([
    this.channel = const MethodChannel('dev.keeplune/capabilities'),
  ]);
  final MethodChannel channel;

  @override
  Future<CapabilityOutcome> invoke(
    Capability capability,
    Map<String, Object?> args,
  ) async {
    try {
      final raw = await channel.invokeMethod<Object?>(capability.name, args);
      if (raw is Map && raw['cancelled'] == true)
        return const CapabilityCancelled();
      return CapabilityOk(raw);
    } on PlatformException catch (e) {
      return CapabilityFailed(e.code);
    } on MissingPluginException {
      return const CapabilityUnimplemented();
    }
  }
}

/// Bridge to Rust's effect runtime (kl_submit_intent / kl_complete_effect).
abstract interface class EffectCore {
  Future<Map<String, Object?>> submitIntent(Map<String, Object?> intent);
  Future<Map<String, Object?>> completeEffect(Map<String, Object?> result);
}

/// Generic host executor: knows no flow. Runs every effect of a Step,
/// returns each result with its original token, and loops until Rust gives
/// a UI state, completion or idle. It never inspects or compares tokens.
class EffectExecutor {
  EffectExecutor(this.core, this.platform);
  final EffectCore core;
  final PlatformCapabilities platform;

  Future<Map<String, Object?>> submit(
    String flow, [
    Map<String, Object?> args = const {},
  ]) async {
    return _drive(await core.submitIntent({'flow': flow, 'args': args}));
  }

  Future<Map<String, Object?>> _drive(Map<String, Object?> step) async {
    var pending = <Map<String, Object?>>[step];
    Map<String, Object?> last = step;
    while (pending.isNotEmpty) {
      final next = <Map<String, Object?>>[];
      for (final current in pending) {
        last = current;
        if (current['kind'] != 'effects') continue;
        final effects = (current['effects'] as List)
            .cast<Map<Object?, Object?>>();
        // Effects in one Step are independent: run them concurrently.
        final steps = await Future.wait(effects.map(_run));
        next.addAll(steps);
      }
      pending = next;
    }
    return last;
  }

  Future<Map<String, Object?>> _run(Map<Object?, Object?> effect) async {
    final capability = Capability.parse(effect['capability'] as String);
    final args = (effect['args'] as Map?)?.cast<String, Object?>() ?? const {};
    final outcome = capability == null
        ? const CapabilityUnimplemented()
        : await platform.invoke(capability, args);
    return core.completeEffect({
      'id': effect['id'],
      'token': effect['token'],
      'outcome': outcome.toJson(),
    });
  }
}
