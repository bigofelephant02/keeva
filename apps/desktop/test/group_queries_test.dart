import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keeplune/bridge/editing_state.dart';
import 'package:keeplune/bridge/group_queries.dart';
import 'synthetic_macos_host.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = coreChannel;
  const session = BridgeUnlockState(
    host: 12,
    handle: 34,
    epoch: 56,
    editable: false,
    selection: 'synthetic',
  );
  tearDown(
    () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null),
  );

  test('group projection resumes from the acknowledged prefix', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'groups');
      expect(call.arguments, {
        'host': 12,
        'handle': 34,
        'epoch': 56,
        'offset': 7,
      });
      return jsonEncode({
        'epoch': 56,
        'total': 8,
        'groups': [
          {
            'id': 'child',
            'parent': 'root',
            'name': 'child',
            'path': 'root/child',
            'depth': 1,
            'has_children': true,
            'entries': 3,
            'recycle_bin': false,
            'recycled': true,
          },
        ],
      });
    });
    final page = await readWorkspaceGroups(
      session,
      count: 1,
      previousIDs: [for (var i = 0; i < 7; i++) 'prefix-$i'],
      previousRevision: BigInt.zero,
      previousTotal: 8,
    );
    expect(page.total, BigInt.from(8));
    expect(page.append, isTrue);
    final group = page.groups.single;
    expect(group.parent, 'root');
    expect(group.hasChildren && group.recycled && !group.recycleBin, isTrue);
  });

  for (final code in ['synthetic_group_locked', 'synthetic_group_transport']) {
    test(
      'group query rejects $code without another channel fallback',
      () async {
        var calls = 0;
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, (call) async {
          calls++;
          throw PlatformException(code: code);
        });
        await expectLater(
          readWorkspaceGroups(session, count: 1),
          throwsA(isA<PlatformException>()),
        );
        expect(calls, 1);
      },
    );
  }

  test('group query rejects a stale epoch projection', () async {
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
      channel,
      (call) async => jsonEncode({'epoch': 55, 'total': 0, 'groups': []}),
    );
    await expectLater(
      readWorkspaceGroups(session, count: 1),
      throwsA(isA<PlatformException>()),
    );
  });
}
