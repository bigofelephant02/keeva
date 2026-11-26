import 'package:flutter/services.dart';

import '../password_generator.dart' show GeneratedPassword;
import '../src/rust/api.dart' as frb;
import 'editing_state.dart';

PlatformException _invalid() =>
    PlatformException(code: 'core_1', message: '生成选项无效，请调整后重试');
PlatformException _revoked() =>
    PlatformException(code: 'core_4', message: '生成请求已取消，请重新打开生成器');
Future<GeneratedPassword> generateDraftPassword(
  BridgeUnlockState session,
  int expectedRevision,
  Map<String, dynamic> input, {
  required bool Function() isCurrent,
}) async {
  if (!isCurrent()) throw _revoked();
  try {
    final phrase = input['mode'] == 'phrase';
    if (!phrase && input['mode'] != 'random') throw _invalid();
    final result = await frb.generateDraftPassword(
      hostHandle: BigInt.from(session.host),
      sessionHandle: BigInt.from(session.handle),
      epoch: BigInt.from(session.epoch),
      expectedRevision: BigInt.from(expectedRevision),
      words: phrase ? input['words'] as int : null,
      options: phrase
          ? null
          : frb.BridgePasswordOptions(
              length: input['length'] as int,
              classes: input['classes'] as int,
              excludeSimilar: input['excludeSimilar'] as bool,
              excluded: input['excluded'] as String,
            ),
    );
    if (!isCurrent()) throw _revoked();
    return GeneratedPassword(result.value, result.entropyBits);
  } on frb.BridgeReadError catch (e) {
    if (!isCurrent()) throw _revoked();
    throw switch (e) {
      frb.BridgeReadError.invalidArgument => _invalid(),
      frb.BridgeReadError.invalidHandle ||
      frb.BridgeReadError.locked ||
      frb.BridgeReadError.staleEpoch => _revoked(),
      frb.BridgeReadError.conflict => PlatformException(
        code: 'core_10',
        message: '密码库已改变，请关闭编辑器后重新打开',
      ),
      _ => PlatformException(code: 'unavailable', message: '暂时无法生成密码，请重试'),
    };
  } on UnimplementedError {
    rethrow;
  } on PlatformException {
    rethrow;
  } catch (_) {
    throw PlatformException(code: 'unavailable', message: '暂时无法生成密码，请重试');
  }
}

Future<GeneratedPassword> generateStandalonePassword(
  Map<String, dynamic> input,
) async {
  try {
    final frb.BridgeStandalonePassword result;
    switch (input['mode']) {
      case 'phrase':
        result = await frb.generateStandalonePassphrase(
          words: input['words'] as int,
          separator: input['separator'] as String,
        );
      case 'random':
        result = await frb.generateStandalonePassword(
          options: frb.BridgePasswordOptions(
            length: input['length'] as int,
            classes: input['classes'] as int,
            excludeSimilar: input['excludeSimilar'] as bool,
            excluded: input['excluded'] as String,
          ),
        );
      default:
        throw _invalid();
    }
    return GeneratedPassword(result.value, result.entropyBits);
  } on frb.BridgeReadError catch (failure) {
    if (failure == frb.BridgeReadError.invalidArgument) throw _invalid();
    throw PlatformException(code: 'unavailable', message: '暂时无法生成密码，请重试');
  }
}
