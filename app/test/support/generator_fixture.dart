import 'package:keelune/src/rust/api/generator.dart';
import 'package:keelune/src/rust/api/session.dart';

import 'access_fixture.dart';

typedef RandomRequest = ({
  String session,
  int length,
  int classes,
  bool excludeSimilar,
  String excluded,
});
typedef PhraseRequest = ({
  String session,
  int words,
  GeneratorSeparatorView separator,
});

class GeneratorFixture extends AccessFixture {
  final random = <RandomRequest>[];
  final phrases = <PhraseRequest>[];
  final copies = <(String, BigInt)>[];
  final discards = <(String, BigInt)>[];
  bool refuseOptions = false;
  int _serial = 0;
  BigInt? get currentCandidate => _serial == 0 ? null : BigInt.from(_serial);

  void resetGenerator() {
    random.clear();
    phrases.clear();
    copies.clear();
    discards.clear();
    refuseOptions = false;
    _serial = 0;
  }

  @override
  GeneratorLimitsView crateApiGeneratorGeneratorLimits() =>
      const GeneratorLimitsView(
        minLength: 8,
        maxLength: 128,
        defaultLength: 24,
        minWords: 6,
        maxWords: 12,
        defaultWords: 6,
        maxExcludedChars: 96,
        defaultClasses: 15,
        defaultExcludeSimilar: true,
        defaultSeparator: GeneratorSeparatorView.hyphen,
      );

  @override
  GeneratorCandidateView crateApiGeneratorGeneratorGenerateRandom({
    required String session,
    required int length,
    required int classes,
    required bool excludeSimilar,
    required String excluded,
  }) {
    random.add((
      session: session,
      length: length,
      classes: classes,
      excludeSimilar: excludeSimilar,
      excluded: excluded,
    ));
    if (refuseOptions) throw GeneratorErrorView.invalidOptions;
    // UI fixtures are visible samples. Rust tests cover real randomness.
    return GeneratorCandidateView(
      id: BigInt.from(++_serial),
      value: 'Keelune·合成示例',
      entropyBits: 24,
    );
  }

  @override
  GeneratorCandidateView crateApiGeneratorGeneratorGeneratePhrase({
    required String session,
    required int words,
    required GeneratorSeparatorView separator,
  }) {
    phrases.add((session: session, words: words, separator: separator));
    return GeneratorCandidateView(
      id: BigInt.from(++_serial),
      value: 'demo-only-synthetic-phrase-preview-sample',
      entropyBits: 24,
    );
  }

  @override
  ReplyView crateApiGeneratorGeneratorCopy({
    required String session,
    required BigInt id,
  }) {
    copies.add((session, id));
    return ReplyView(
      changed: false,
      effects: const [],
      events: [
        EventView.clipboardCopied(
          source: ClipboardSourceView.generator,
          field: const ClipboardFieldView.generatedPassword(),
          clearAfterMs: BigInt.from(30000),
        ),
      ],
    );
  }

  @override
  void crateApiGeneratorGeneratorDiscard({
    required String session,
    required BigInt id,
  }) => discards.add((session, id));
}
