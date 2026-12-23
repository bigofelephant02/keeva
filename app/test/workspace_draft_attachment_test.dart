import 'dart:async';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keeva/pages/app_shell.dart';
import 'package:keeva/src/rust/api/session.dart';
import 'package:keeva/src/rust/api/session_views.dart';
import 'package:keeva/src/rust/api/workspace_draft.dart';
import 'package:keeva/src/rust/frb_generated.dart';
import 'package:keeva/ui/glyphs.dart';
import 'package:keeva/ui/ui.dart';
import 'package:material_ui/material_ui.dart';

import 'support/draft_fixture.dart';
import 'support/workspace_harness.dart';

const _platform = MethodChannel('keeva/platform');

const selectedFile = {
  'reference': 'fixture-reference',
  'displayName': '合成交接清单_v2.txt',
};

ReplyView pickAttachment() => attachmentReply(
  effects: [
    EffectView.pickOpenFile(token: BigInt.from(71), extensions: const []),
  ],
);

ReplyView readAttachment(String reference) => attachmentReply(
  effects: [
    EffectView.readFile(
      token: BigInt.from(72),
      reference: reference,
      maxBytes: BigInt.from(1024),
    ),
  ],
);

void main() {
  final api = WorkspaceDraftFixture();
  RustLib.initMock(api: api);
  setUp(api.resetDraft);

  final button = workspaceKey('workspace-draft-add-attachment');

  Future<void> scrollTo(WidgetTester t, Finder target) async {
    await t.scrollUntilVisible(
      target,
      280,
      scrollable: find
          .descendant(
            of: workspaceKey('workspace-draft-editor'),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await t.pumpAndSettle();
  }

  Future<void> edit(WidgetTester t, {bool phone = false}) async {
    await mountWorkspace(
      t,
      api,
      inputPlatform: phone ? TargetPlatform.iOS : TargetPlatform.macOS,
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

  for (final phone in [false, true]) {
    final layout = phone ? '窄屏' : '宽屏';
    testWidgets('$layout附件名称、规格和移除按钮同排', (t) async {
      const name = '合成交接清单合成交接清单_v2.txt';
      api.initialAttachments = [
        draftAttachment(
          name: name,
          size: BigInt.from(148),
          state: DraftAttachmentStateView.saved,
        ),
      ];
      await edit(t, phone: phone);
      final remove = find.bySemanticsLabel('移除$name');
      await scrollTo(t, remove);
      final filename = t.getRect(find.textContaining('_v2.txt'));
      final size = t.getRect(find.text('148 B'));
      final action = t.getRect(remove);
      expect(filename.center.dy, closeTo(size.center.dy, 1));
      expect(action.center.dy, closeTo(size.center.dy, 1));
      expect(filename.right, lessThan(size.left));
      expect(size.right, lessThan(action.left));
    });

    testWidgets('$layout验证码弹层位置与按钮热区符合规范', (t) async {
      await edit(t, phone: phone);
      final trigger = workspaceKey('workspace-draft-totp');
      await scrollTo(t, trigger);
      await t.tap(trigger);
      await t.pumpAndSettle();
      final shell = find.byType(KDialogShell);
      Finder inside(Finder target) =>
          find.descendant(of: shell, matching: target);
      void expectPanelGeometry(Rect surface, Rect bounds) {
        expect(surface.center.dx, closeTo(bounds.center.dx, 1));
        if (phone) {
          expect(surface.bottom, closeTo(bounds.bottom, 1));
          expect(surface.height, lessThan(bounds.height));
        } else {
          expect(surface.center.dy, closeTo(bounds.center.dy, 1));
          expect(surface.width, lessThan(bounds.width));
        }
      }

      expectPanelGeometry(
        t.getRect(inside(find.byType(KGlassSurface))),
        t.getRect(shell),
      );
      final close = inside(find.byType(KIconAction));
      final minimumTarget = KUi.of(t.element(shell)).metrics.target;
      if (!phone) {
        expect(t.getSize(close), Size.square(minimumTarget));
        final cancel = inside(find.widgetWithText(KButton, '取消'));
        expect(
          t.getSize(cancel).shortestSide,
          greaterThanOrEqualTo(minimumTarget),
        );
      } else {
        expect(
          inside(
            find.byWidgetPredicate(
              (w) => w is KIconAction && w.glyph == Glyph.close,
            ),
          ),
          findsOneWidget,
        );
        final cancel = inside(find.widgetWithText(KButton, '取消'));
        expect(cancel, findsOneWidget);
        expect(
          t.getSize(cancel).shortestSide,
          greaterThanOrEqualTo(minimumTarget),
        );
      }
      await tapWorkspace(t, 'workspace-totp-manual');
      await t.enterText(
        inside(
          find.descendant(
            of: workspaceKey('workspace-draft-prompt-input'),
            matching: find.byType(EditableText),
          ),
        ),
        'synthetic-manual-input',
      );
      await t.pump();
      await tapWorkspace(t, 'workspace-totp-manual-preview');
      expectPanelGeometry(
        t.getRect(inside(find.byType(KGlassSurface))),
        t.getRect(shell),
      );
      for (final label in ['取消', '添加']) {
        final action = inside(find.widgetWithText(KButton, label));
        expect(
          t.getSize(action).shortestSide,
          greaterThanOrEqualTo(minimumTarget),
        );
      }
    });
  }

  testWidgets('将有界读取结果和不透明操作号交回 Rust，按返回结果显示附件', (t) async {
    final calls = <String>[];
    proxy(t, (call) {
      calls.add(call.method);
      return switch (call.method) {
        'pickOpenFile' => selectedFile,
        'readFile' => {
          'bytes': Uint8List.fromList([1, 2, 3]),
          'identity': {'scope': 'fixture', 'value': 'file-object'},
        },
        _ => null,
      };
    });
    api.attachmentRequest = pickAttachment;
    api.attachmentReceipt = (outcome) => switch (outcome) {
      OutcomeInput_OpenFilePicked(:final file?) => readAttachment(
        file.reference,
      ),
      OutcomeInput_FileRead(read: FileReadView()) => attachmentReply(
        effects: const [
          EffectView.releaseReference(reference: 'fixture-reference'),
        ],
        status: DraftAttachmentStatusView.accepted(
          draft: api.attachmentView(
            draftAttachment(
              name: '合成交接清单_v2.txt',
              size: BigInt.from(148),
              state: DraftAttachmentStateView.added,
            ),
          ),
        ),
      ),
      _ => throw StateError('Unexpected file receipt'),
    };
    await edit(t);
    await scrollTo(t, button);
    await tapWorkspace(t, 'workspace-draft-add-attachment');
    expect(api.attachmentPicks.single, ('fixture-revision-0', BigInt.one));
    expect(calls, ['pickOpenFile', 'readFile', 'releaseReference']);
    final receipt = api.attachmentReceipts.last as OutcomeInput_FileRead;
    expect(receipt.token, BigInt.from(72));
    expect(receipt.read?.identity?.value, 'file-object');
    expect(receipt.read?.bytes, Uint8List(3));
    final remove = find.bySemanticsLabel('移除合成交接清单_v2.txt');
    expect(remove, findsOneWidget);
    await scrollTo(t, remove);
    expect(find.text('148 B'), findsOneWidget);
    await t.tap(remove);
    await t.pumpAndSettle();
    expect(find.text('移除附件？'), findsOneWidget);
    await t.tap(find.widgetWithText(KButton, '移除'));
    await t.pumpAndSettle();
    expect(api.updates.last.change.kind, DraftChangeKindView.removeAttachment);
    expect(api.updates.last.change.text, '合成交接清单_v2.txt');
  });

  testWidgets('同名对话框只交回继续替换或取消，更新后显示待替换', (t) async {
    api.initialAttachments = [
      draftAttachment(
        name: '合成交接清单_v2.txt',
        size: BigInt.from(148),
        state: DraftAttachmentStateView.saved,
      ),
    ];
    proxy(t, (call) => call.method == 'pickOpenFile' ? selectedFile : null);
    api.attachmentRequest = pickAttachment;
    api.attachmentReceipt = (_) => attachmentReply(
      status: DraftAttachmentStatusView.confirmReplacement(
        token: BigInt.from(89),
        name: '合成交接清单_v2.txt',
      ),
    );
    api.attachmentDecision = (replace) => attachmentReply(
      status: replace
          ? DraftAttachmentStatusView.accepted(
              draft: api.attachmentView(
                draftAttachment(
                  name: '合成交接清单_v2.txt',
                  size: BigInt.from(168),
                  state: DraftAttachmentStateView.replacement,
                ),
              ),
            )
          : null,
    );
    await edit(t, phone: true);
    await scrollTo(t, button);
    await tapWorkspace(t, 'workspace-draft-add-attachment');
    expect(find.text('覆盖同名附件？'), findsOneWidget);
    await t.sendKeyEvent(LogicalKeyboardKey.escape);
    await t.pumpAndSettle();
    expect(api.attachmentDecisions.single, (BigInt.from(89), false));
    expect(api.current!.revision, 'fixture-revision-0');
    expect(api.current!.attachments.single.size, BigInt.from(148));
    await scrollTo(t, button);
    await tapWorkspace(t, 'workspace-draft-add-attachment');
    await t.tap(find.text('覆盖'));
    await t.pumpAndSettle();
    expect(api.attachmentDecisions.last, (BigInt.from(89), true));
    expect(find.text('168 B · 待覆盖'), findsOneWidget);
    expect(t.widget<KButton>(button).onPressed, isNotNull);
  });

  testWidgets('文件读取失败保留草稿输入，仍可重新选择', (t) async {
    proxy(
      t,
      (call) => switch (call.method) {
        'pickOpenFile' => selectedFile,
        'readFile' => throw PlatformException(code: 'permissionDenied'),
        _ => null,
      },
    );
    api.attachmentRequest = pickAttachment;
    api.attachmentReceipt = (outcome) => switch (outcome) {
      OutcomeInput_OpenFilePicked(:final file?) => readAttachment(
        file.reference,
      ),
      OutcomeInput_FileRead(:final error?) => attachmentReply(
        status: DraftAttachmentStatusView.readFailed(error: error),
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
    await scrollTo(t, button);
    await tapWorkspace(t, 'workspace-draft-add-attachment');
    expect(
      (api.attachmentReceipts.last as OutcomeInput_FileRead).error,
      FileErrorView.permissionDenied,
    );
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
    api.attachmentRequest = pickAttachment;
    api.attachmentReceipt = (outcome) => attachmentReply(
      effects: [
        EffectView.releaseReference(
          reference: (outcome as OutcomeInput_OpenFilePicked).file!.reference,
        ),
      ],
    );
    await edit(t, phone: true);
    await scrollTo(t, button);
    await t.tap(button);
    await t.pump();
    expect(workspaceKey('workspace-draft-lock'), findsNothing);
    await t.widget<AppShell>(find.byType(AppShell)).host.run(lock());
    await t.pumpAndSettle();
    expect(workspaceKey('workspace-draft-editor'), findsNothing);
    selection.complete(selectedFile);
    await t.pumpAndSettle();
    expect(
      (api.attachmentReceipts.single as OutcomeInput_OpenFilePicked).token,
      BigInt.from(71),
    );
    expect(released, ['fixture-reference']);
    expect(workspaceKey('workspace-draft-editor'), findsNothing);
  });
}
