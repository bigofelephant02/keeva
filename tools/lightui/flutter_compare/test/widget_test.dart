import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:lightui_compare/main.dart';

void main() {
  testWidgets('comparison page has the same basic workload', (tester) async {
    await tester.pumpWidget(const Sample());
    expect(find.text('Light UI core'), findsOneWidget);
    expect(find.text('Action'), findsOneWidget);
    expect(find.byType(TextField), findsOneWidget);
    expect(find.byType(Checkbox), findsOneWidget);
    expect(find.byType(Slider), findsOneWidget);
    expect(find.text('Item 1'), findsOneWidget);
  });
}
