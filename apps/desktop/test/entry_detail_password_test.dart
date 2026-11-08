import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keeplune/application/vault_workspace_access.dart';
import 'package:keeplune/application/vault_workspace_page.dart';
import 'package:keeplune/src/rust/api.dart';
import 'package:keeplune_ui/keeplune_ui.dart';

class _UsernameOnlyAccess implements VaultWorkspaceAccess {
  _UsernameOnlyAccess({this.recycled = false});

  final bool recycled;
  final reads = <String>[];

  @override
  bool get active => true;

  @override
  bool get canCopy => true;

  @override
  bool get canOpenWebsite => false;

  @override
  Future<BridgeEntryDetail> detail(String id) async => BridgeEntryDetail(
    epoch: BigInt.one,
    revision: BigInt.one,
    id: id,
    fields: [
      const BridgeEntryField(name: 'UserName', protected: false, empty: false),
      const BridgeEntryField(name: 'Password', protected: true, empty: true),
      if (recycled)
        const BridgeEntryField(name: 'otp', protected: true, empty: false),
    ],
    location: recycled
        ? const BridgeEntryLocation(group: 'trash', name: '回收站', recycled: true)
        : null,
    tags: const [],
    inheritedTags: recycled ? const ['工作'] : const [],
  );

  @override
  Future<String> field(String id, String name, int revision) async {
    reads.add(name);
    return 'synthetic-user';
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  testWidgets('shows an unfilled password without reading or offering actions', (
    tester,
  ) async {
    final access = _UsernameOnlyAccess();
    await tester.pumpWidget(
      MaterialApp(
        theme: const KDesign(
          profile: KProfile.desktop,
          brightness: Brightness.light,
        ).theme(),
        home: Scaffold(
          body: VaultEntryDetailPane(
            access: access,
            id: 'synthetic-entry',
            title: 'Synthetic entry',
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('synthetic-user'), findsOneWidget);
    final passwordRow = find.ancestor(
      of: find.text('未填写'),
      matching: find.byType(KDetailField),
    );
    expect(passwordRow, findsOneWidget);
    expect(
      find.descendant(of: passwordRow, matching: find.text('密码')),
      findsOneWidget,
    );
    expect(
      find.descendant(of: passwordRow, matching: find.byType(KIconButton)),
      findsNothing,
    );
    expect(access.reads, ['UserName']);
  });

  testWidgets('shows inherited tags without loading TOTP for a recycled entry', (
    tester,
  ) async {
    final access = _UsernameOnlyAccess(recycled: true);
    await tester.pumpWidget(
      MaterialApp(
        theme: const KDesign(
          profile: KProfile.desktop,
          brightness: Brightness.light,
        ).theme(),
        home: Scaffold(
          body: VaultEntryDetailPane(
            access: access,
            id: 'recycled-entry',
            title: 'Recycled entry',
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();

    expect(find.text('工作 · 继承'), findsOneWidget);
    expect(find.text('暂时无法加载验证码。'), findsNothing);
    expect(access.reads, ['UserName']);
  });
}
