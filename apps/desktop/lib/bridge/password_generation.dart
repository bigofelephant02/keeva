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
  final phrase = input['mode'] == 'phrase';
  if ((!phrase && input['mode'] != 'random') ||
      input.keys.any(
        (key) =>
            !(phrase
                    ? {'mode', 'words'}
                    : {
                        'mode',
                        'length',
                        'classes',
                        'excludeSimilar',
                        'excluded',
                      })
                .contains(key),
      ) ||
      expectedRevision < 0 ||
      expectedRevision > 0x7fffffffffffffff)
    throw _invalid();
  final length = input['length'],
      classes = input['classes'],
      excludeSimilar = input['excludeSimilar'],
      excluded = input['excluded'],
      words = input['words'];
  if (phrase) {
    if (words is! int || words < 6 || words > 12) throw _invalid();
  } else if (length is! int ||
      length < 8 ||
      length > 128 ||
      classes is! int ||
      classes < 1 ||
      classes > 15 ||
      excludeSimilar is! bool ||
      excluded is! String ||
      excluded.length > 96 ||
      excluded.runes.any((rune) => rune < 0x20 || rune > 0x7e)) {
    throw _invalid();
  }
  try {
    final result = phrase
        ? await frb.generatePassphrase(
            hostHandle: BigInt.from(session.host),
            sessionHandle: BigInt.from(session.handle),
            epoch: BigInt.from(session.epoch),
            words: words as int,
          )
        : await frb.generatePassword(
            hostHandle: BigInt.from(session.host),
            sessionHandle: BigInt.from(session.handle),
            epoch: BigInt.from(session.epoch),
            options: frb.BridgePasswordOptions(
              length: length as int,
              classes: classes as int,
              excludeSimilar: excludeSimilar as bool,
              excluded: excluded as String,
            ),
          );
    if (!isCurrent()) throw _revoked();
    if (result.epoch != BigInt.from(session.epoch))
      throw frb.BridgeReadError.staleEpoch;
    if (result.revision != BigInt.from(expectedRevision))
      throw frb.BridgeReadError.conflict;
    final value = result.value;
    if (result.entropyBits < 0 ||
        result.entropyBits > 1000 ||
        value.isEmpty ||
        value.length > 128 ||
        value.runes.any((rune) => rune < 0x20 || rune > 0x7e) ||
        (phrase
            ? (value.split(' ').length != words ||
                  value.split(' ').any((word) => word.isEmpty))
            : value.length != length))
      throw StateError('Invalid bounded generator response');
    return GeneratedPassword(value, result.entropyBits);
  } on frb.BridgeReadError catch (e) {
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
