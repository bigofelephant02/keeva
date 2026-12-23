import 'package:keeva/src/rust/api/generator.dart';
import 'package:keeva/src/rust/api/session_views.dart';
import 'package:keeva/src/rust/api/ui.dart';

import 'access_fixture.dart';

typedef RandomRequest = ({
  String? session,
  int length,
  int classes,
  bool excludeSimilar,
  String excluded,
});
typedef PhraseRequest = ({
  String? session,
  int words,
  GeneratorSeparatorView separator,
});

class GeneratorFixture extends AccessFixture {
  final random = <RandomRequest>[];
  final phrases = <PhraseRequest>[];
  final copies = <(String?, BigInt)>[];
  final discards = <(String?, BigInt)>[];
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
  CharacterClassesView crateApiGeneratorGeneratorCharacterClassesAll() =>
      const CharacterClassesView(
        uppercase: true,
        lowercase: true,
        digits: true,
        symbols: true,
      );

  @override
  CharacterClassesView crateApiGeneratorGeneratorCharacterClassesFromBits({
    required int bits,
  }) {
    if (bits <= 0 || bits > 15) {
      throw GeneratorErrorView.invalidOptions;
    }
    return CharacterClassesView(
      uppercase: (bits & 1) != 0,
      lowercase: (bits & 2) != 0,
      digits: (bits & 4) != 0,
      symbols: (bits & 8) != 0,
    );
  }

  @override
  int crateApiGeneratorGeneratorCharacterClassesBits({
    required CharacterClassesView classes,
  }) {
    crateApiGeneratorGeneratorCharacterClassesValidate(classes: classes);
    var bits = 0;
    if (classes.uppercase) bits |= 1;
    if (classes.lowercase) bits |= 2;
    if (classes.digits) bits |= 4;
    if (classes.symbols) bits |= 8;
    return bits;
  }

  @override
  bool crateApiGeneratorGeneratorCharacterClassesContains({
    required CharacterClassesView classes,
    required CharacterClassView class_,
  }) => switch (class_) {
    CharacterClassView.uppercase => classes.uppercase,
    CharacterClassView.lowercase => classes.lowercase,
    CharacterClassView.digits => classes.digits,
    CharacterClassView.symbols => classes.symbols,
  };

  @override
  CharacterClassesView crateApiGeneratorGeneratorCharacterClassesToggle({
    required CharacterClassesView classes,
    required CharacterClassView class_,
    required bool selected,
  }) {
    final next = CharacterClassesView(
      uppercase: class_ == CharacterClassView.uppercase
          ? selected
          : classes.uppercase,
      lowercase: class_ == CharacterClassView.lowercase
          ? selected
          : classes.lowercase,
      digits: class_ == CharacterClassView.digits ? selected : classes.digits,
      symbols: class_ == CharacterClassView.symbols
          ? selected
          : classes.symbols,
    );
    return crateApiGeneratorGeneratorCharacterClassesValidate(classes: next);
  }

  @override
  CharacterClassesView crateApiGeneratorGeneratorCharacterClassesValidate({
    required CharacterClassesView classes,
  }) {
    if (!(classes.uppercase ||
        classes.lowercase ||
        classes.digits ||
        classes.symbols)) {
      throw GeneratorErrorView.invalidOptions;
    }
    return classes;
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
    String? session,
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
      value: 'Keeva·合成示例',
      entropyBits: 24,
    );
  }

  @override
  GeneratorCandidateView crateApiGeneratorGeneratorGeneratePhrase({
    String? session,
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
  CommandResultView crateApiGeneratorGeneratorCopy({
    String? session,
    required BigInt id,
  }) {
    copies.add((session, id));
    return commandResult(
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
    String? session,
    required BigInt id,
  }) => discards.add((session, id));
}
