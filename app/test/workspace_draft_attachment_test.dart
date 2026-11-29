import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keelune/pages/app_shell.dart';
import 'package:keelune/src/rust/api/session.dart';
import 'package:keelune/src/rust/api/workspace_draft.dart';
import 'package:keelune/src/rust/frb_generated.dart';
import 'package:keelune/ui/ui.dart';
import 'package:material_ui/material_ui.dart';

import 'support/draft_fixture.dart';
import 'support/workspace_harness.dart';

const _platform = MethodChannel('keelune/platform');

const selectedFile = {
  'reference': 'fixture-reference',
  'displayName': '合成交接清单_v2.txt',
};

DraftAttachmentReplyView nextEffect(
  EffectKind kind,
  int token, {
  String reference = '',
}) => DraftAttachmentReplyView(
  effects: [attachmentEffect(kind, token, reference: reference)],
);

void main() {
  final api = WorkspaceDraftFixture();
  RustLib.initMock(api: api);
  setUp(api.resetDraft);

  final button = workspaceKey('workspace-draft-add-attachment');

  Future<void> edit(WidgetTester t, {bool phone = false}) async {
    await mountWorkspace(
      t,
      api,
      size: phone ? const Size(390, 844) : const Size(1280, 800),
    );
    await tapWorkspace(t, 'entry-synthetic');
    await tapWorkspace(t, 'workspace-edit-entry');
  }

  void proxy(WidgetTester t, FutureOr<Object?> Function(MethodCall) handler) {
    final messenger = t.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(
      _platform,
      (call) async => handler(call),
    );
    addTearDown(() => messenger.setMockMethodCallHandler(_platform, null));
  }

  testWidgets('将系统文件描述符和不透明操作号交回 Rust，按返回结果显示附件', (t) async {
    final calls = <String>[];
    proxy(t, (call) {
      calls.add(call.method);
      return switch (call.method) {
        'pickOpenFile' => selectedFile,
        'beginAccess' => 'fixture-lease',
        'openFd' => 87,
        'fileIdentity' => {'scope': 'fixture', 'value': 'file-object'},
        _ => null,
      };
    });
    api.attachmentRequest = () => nextEffect(EffectKind.pickOpenFile, 71);
    api.attachmentReceipt = (outcome) => switch (outcome.kind) {
      OutcomeKind.fileSelected => nextEffect(
        EffectKind.beginAccess,
        72,
        reference: outcome.selection!.reference,
      ),
      OutcomeKind.accessLease => nextEffect(
        EffectKind.openFile,
        73,
        reference: outcome.lease!,
      ),
      OutcomeKind.fileOpened => DraftAttachmentReplyView(
        effects: [
          attachmentEffect(EffectKind.endAccess, 0, reference: 'fixture-lease'),
          attachmentEffect(
            EffectKind.releaseReference,
            0,
            reference: 'fixture-reference',
          ),
        ],
        draft: api.attachmentView(
          DraftAttachmentView(
            name: '合成交接清单_v2.txt',
            size: BigInt.from(148),
            state: DraftAttachmentStateView.added,
          ),
        ),
      ),
      _ => throw StateError('Unexpected file receipt'),
    };
    await edit(t);
    await tapWorkspace(t, 'workspace-draft-add-attachment');
    expect(api.attachmentPicks.single, ('fixture-revision-0', BigInt.one));
    expect(calls, [
      'pickOpenFile',
      'beginAccess',
      'openFd',
      'fileIdentity',
      'endAccess',
      'releaseReference',
    ]);
    final receipt = api.attachmentReceipts.last;
    expect(receipt.fd, 87);
    expect(receipt.token, BigInt.from(73));
    expect(receipt.bytes, isEmpty);
    final remove = find.bySemanticsLabel('移除合成交接清单_v2.txt');
    expect(remove, findsOneWidget);
    await t.ensureVisible(remove);
    expect(find.text('148 B'), findsOneWidget);
  });

  testWidgets('同名对话框只交回继续替换或取消，更新后显示待替换', (t) async {
    api.initialAttachments = [
      DraftAttachmentView(
        name: '合成交接清单_v2.txt',
        size: BigInt.from(148),
        state: DraftAttachmentStateView.saved,
      ),
    ];
    proxy(t, (call) => call.method == 'pickOpenFile' ? selectedFile : null);
    api.attachmentRequest = () => nextEffect(EffectKind.pickOpenFile, 71);
    api.attachmentReceipt = (_) => DraftAttachmentReplyView(
      effects: const [],
      decision: DraftAttachmentDecisionView(
        token: BigInt.from(89),
        name: '合成交接清单_v2.txt',
      ),
    );
    api.attachmentDecision = (replace) => DraftAttachmentReplyView(
      effects: const [],
      draft: replace
          ? api.attachmentView(
              DraftAttachmentView(
                name: '合成交接清单_v2.txt',
                size: BigInt.from(168),
                state: DraftAttachmentStateView.replacement,
              ),
            )
          : null,
    );
    await edit(t, phone: true);
    await t.scrollUntilVisible(
      button,
      280,
      scrollable: find
          .descendant(
            of: workspaceKey('workspace-draft-editor'),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await tapWorkspace(t, 'workspace-draft-add-attachment');
    expect(find.text('替换同名附件？'), findsOneWidget);
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pumpAndSettle();
    expect(api.attachmentDecisions.single, (BigInt.from(89), false));
    expect(api.current!.revision, 'fixture-revision-0');
    expect(api.current!.attachments.single.size, BigInt.from(148));
    await tapWorkspace(t, 'workspace-draft-add-attachment');
    await t.tap(find.text('替换'));
    await t.pumpAndSettle();
    expect(api.attachmentDecisions.last, (BigInt.from(89), true));
    expect(find.text('168 B · 待替换'), findsOneWidget);
    expect(t.widget<KButton>(button).onPressed, isNotNull);
  });

  testWidgets('文件读取失败保留草稿输入，仍可重新选择', (t) async {
    proxy(
      t,
      (call) => switch (call.method) {
        'pickOpenFile' => selectedFile,
        'beginAccess' => 'fixture-lease',
        'openFd' => throw PlatformException(code: 'permissionDenied'),
        _ => null,
      },
    );
    api.attachmentRequest = () => nextEffect(EffectKind.pickOpenFile, 71);
    api.attachmentReceipt = (outcome) => switch (outcome.kind) {
      OutcomeKind.fileSelected => nextEffect(
        EffectKind.beginAccess,
        72,
        reference: outcome.selection!.reference,
      ),
      OutcomeKind.accessLease => nextEffect(
        EffectKind.openFile,
        73,
        reference: outcome.lease!,
      ),
      OutcomeKind.accessFailed => DraftAttachmentReplyView(
        effects: const [],
        fileError: outcome.error,
      ),
      _ => throw StateError('Unexpected file receipt'),
    };
    await edit(t);
    final title = find.descendant(
      of: workspaceKey('workspace-draft-title'),
      matching: find.byType(EditableText),
    );
    await t.enterText(title, '合成修改仍保留');
    await t.pumpAndSettle();
    await tapWorkspace(t, 'workspace-draft-add-attachment');
    expect(api.attachmentReceipts.last.error, FileErrorView.permissionDenied);
    expect(api.current!.fields.first.value, '合成修改仍保留');
    expect(api.current!.attachments, isEmpty);
    expect(find.text('没有读取附件的权限'), findsOneWidget);
    expect(t.widget<KButton>(button).onPressed, isNotNull);
  });

  testWidgets('锁定卸载编辑器，迟到的系统选择仍交回 Rust 归还引用', (t) async {
    final selection = Completer<Map<String, String>>();
    final released = <String>[];
    proxy(t, (call) {
      if (call.method == 'pickOpenFile') return selection.future;
      if (call.method == 'releaseReference') {
        released.add((call.arguments as Map)['reference'] as String);
      }
      return null;
    });
    api.attachmentRequest = () => nextEffect(EffectKind.pickOpenFile, 71);
    api.attachmentReceipt = (outcome) => nextEffect(
      EffectKind.releaseReference,
      0,
      reference: outcome.selection!.reference,
    );
    await edit(t);
    await t.ensureVisible(button);
    await t.pumpAndSettle();
    await t.tap(button);
    await t.pump();
    final host = t.widget<AppShell>(find.byType(AppShell)).host;
    await host.run(lock());
    await t.pumpAndSettle();
    expect(workspaceKey('workspace-draft-editor'), findsNothing);
    selection.complete(selectedFile);
    await t.pumpAndSettle();
    expect(api.attachmentReceipts.single.token, BigInt.from(71));
    expect(released, ['fixture-reference']);
    expect(workspaceKey('workspace-draft-editor'), findsNothing);
  });
}
