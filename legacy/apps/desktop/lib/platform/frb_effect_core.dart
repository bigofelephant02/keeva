import 'dart:convert';

import '../src/rust/api.dart' as rust;
import 'capabilities.dart';

/// EffectCore over FRB. Pure transport: JSON in, JSON out, no interpretation.
class FrbEffectCore implements EffectCore {
  const FrbEffectCore();

  @override
  Future<Map<String, Object?>> submitIntent(
    Map<String, Object?> intent,
  ) async =>
      _decode(await rust.effectSubmitIntent(intentJson: jsonEncode(intent)));

  @override
  Future<Map<String, Object?>> completeEffect(
    Map<String, Object?> result,
  ) async => _decode(await rust.effectComplete(resultJson: jsonEncode(result)));

  static Map<String, Object?> _decode(String json) =>
      (jsonDecode(json) as Map).cast<String, Object?>();
}
