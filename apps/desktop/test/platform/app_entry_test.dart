import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keeplune/application/app_entry.dart';
import 'package:keeplune/platform/composition.dart';
import 'package:keeplune/platform/contracts.dart';

class CountingRuntime implements CoreRuntime {
  int starts = 0;
  @override
  Future<void> initialize() async {
    starts++;
  }
}

void main() {
  testWidgets('welcome renders without initializing unavailable runtime', (
    tester,
  ) async {
    final runtime = CountingRuntime();
    final services = PlatformServices(
      capabilities: {},
      locations: UnsupportedLocations(),
      runtime: runtime,
    );
    await tester.pumpWidget(
      ProviderScope(
        overrides: [platformServicesProvider.overrideWithValue(services)],
        child: const AppEntry(readyApplication: Text('session UI')),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('打开密码库'), findsOneWidget);
    expect(find.text('新建密码库'), findsOneWidget);
    expect(find.text('session UI'), findsNothing);
    expect(runtime.starts, 0);
    await tester.tap(find.text('打开密码库'));
    await tester.pumpAndSettle();
    expect(find.text('此版本暂不支持密码库操作。'), findsOneWidget);
    expect(runtime.starts, 0);
  });
}
