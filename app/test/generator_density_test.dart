import 'package:flutter_test/flutter_test.dart';
import 'package:keelune/src/rust/api/generator.dart';
import 'package:keelune/src/rust/frb_generated.dart';
import 'package:material_ui/material_ui.dart';

import 'support/draft_fixture.dart';
import 'support/workspace_harness.dart';

class _CandidateFixture extends WorkspaceDraftFixture {
  int sampleLength = 8;

  @override
  GeneratorCandidateView crateApiGeneratorGeneratorGenerateRandom({
    String? session,
    required int length,
    required int classes,
    required bool excludeSimilar,
    required String excluded,
  }) => GeneratorCandidateView(
    id: BigInt.from(sampleLength),
    value: 'x' * sampleLength,
    entropyBits: 24,
  );
}

void main() {
  final api = _CandidateFixture();
  RustLib.initMock(api: api);
  testWidgets('候选区随多行文本增高，超长文本在区内滚动', (t) async {
    await mountWorkspace(t, api, textScale: 1.5);
    await tapWorkspace(t, 'workspace-generator');
    double height() => t.getSize(workspaceKey('generator-candidate')).height;
    final shortHeight = height();
    api.sampleLength = 120;
    await tapWorkspace(t, 'generator-regenerate');
    final longHeight = height();
    expect(longHeight, greaterThan(shortHeight));
    api.sampleLength = 128;
    await tapWorkspace(t, 'generator-regenerate');
    expect(height(), longHeight);
    final scroll = find.descendant(
      of: workspaceKey('generator-candidate'),
      matching: find.byType(Scrollable),
    );
    expect(
      t.state<ScrollableState>(scroll).position.maxScrollExtent,
      isPositive,
    );
  });
}
