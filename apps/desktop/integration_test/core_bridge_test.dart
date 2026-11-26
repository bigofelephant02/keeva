import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:keelune/main.dart' as app;

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();

  testWidgets('UI 通过 facade 调到 Rust core', (tester) async {
    await app.main();
    await tester.pumpAndSettle();
    expect(find.text('Keelune core 0.1.0'), findsOneWidget);
  });
}
