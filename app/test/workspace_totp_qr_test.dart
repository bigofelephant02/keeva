import 'dart:async';

import 'package:flutter/foundation.dart'
    show debugDefaultTargetPlatformOverride;
import 'package:flutter/scheduler.dart' show SchedulerBinding, SchedulerPhase;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:keeva/host/effect_host.dart';
import 'package:keeva/pages/app_shell.dart';
import 'package:keeva/pages/workspace_totp_setup.dart';
import 'package:keeva/platform/platform_channel.dart';
import 'package:keeva/src/rust/api/access.dart';
import 'package:keeva/src/rust/api/session_views.dart';
import 'package:keeva/src/rust/api/ui.dart';
import 'package:keeva/src/rust/api/workspace_draft.dart';
import 'package:keeva/src/rust/frb_generated.dart';
import 'package:keeva/theme/theme.dart';
import 'package:keeva/ui/ui.dart';
import 'package:material_ui/material_ui.dart';

import 'support/access_fixture.dart' show unchanged;
import 'support/draft_fixture.dart';
import 'support/workspace_harness.dart';

class _PhaseRecordingHost extends EffectHost {
  _PhaseRecordingHost()
    : super(const PlatformChannel(), observeSystemEvents: false);

  final runPhases = <SchedulerPhase>[];

  @override
  Future<List<EventView>> run(FutureOr<CommandResultView> response) {
    runPhases.add(SchedulerBinding.instance.schedulerPhase);
    return super.run(response);
  }
}

class _DropSink {
  final controller = StreamController<DroppedFile>.broadcast(sync: true);
  void success(Map<String, Object?> event) {
    if (event['event'] == 'fileDropped') {
      controller.add(DroppedFile(event['handle']! as String));
    }
  }

  void close() => unawaited(controller.close());
}

class _DropPlatform extends PlatformChannel {
  const _DropPlatform(this.drops);
  final Stream<DroppedFile> drops;
  @override
  Stream<DroppedFile> fileDrops() => drops;
}

class _DelayedTotpHost extends EffectHost {
  _DelayedTotpHost({
    PlatformChannel platform = const PlatformChannel(),
    super.observeSystemEvents = false,
    super.observeFileDrops = false,
    super.attachUiFn,
    super.takeUiBootstrapFn,
    super.detachUiFn,
  }) : super(platform);

  final pendingReads = <Completer<CommandResultView>>[];
  bool expectRead = false;
  var _nextRead = 0;

  @override
  Future<List<EventView>> run(FutureOr<CommandResultView> response) {
    if (expectRead && _nextRead < pendingReads.length) {
      expectRead = false;
      final completer = pendingReads[_nextRead++];
      return super.run(completer.future);
    }
    return super.run(response);
  }
}

void main() {
  final api = WorkspaceDraftFixture();
  RustLib.initMock(api: api);
  const channel = MethodChannel('keeva/ui');
  final candidateA = BigInt.parse('18446744073709551614');
  final candidateB = BigInt.parse('18446744073709551613');

  _DelayedTotpHost? delayedHost;

  setUp(() {
    api.resetDraft();
    delayedHost = null;
    TestWidgetsFlutterBinding.ensureInitialized()
        .platformDispatcher
        .accessibilityFeaturesTestValue = const FakeAccessibilityFeatures(
      disableAnimations: true,
    );
  });
  tearDown(() {
    TestWidgetsFlutterBinding.ensureInitialized().platformDispatcher
        .clearAccessibilityFeaturesTestValue();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  Finder input() => find.descendant(
    of: workspaceKey('workspace-draft-prompt-input'),
    matching: find.byType(EditableText),
  );
  EffectHost host(WidgetTester t) =>
      t.widget<AppShell>(find.byType(AppShell)).host;

  Future<_DropSink?> openSetup(
    WidgetTester t, {
    Size size = const Size(1280, 1000),
    double textScale = 1,
    TargetPlatform inputPlatform = TargetPlatform.macOS,
    bool nativeDrops = false,
  }) async {
    _DropSink? sink;
    if (nativeDrops) {
      sink = _DropSink();
      addTearDown(sink.close);
      delayedHost?.dispose();
      final pending = delayedHost?.pendingReads ?? const [];
      final prevRequest = api.totpRequest;
      final prevDrop = api.totpDrop;
      final dropPlatform = _DropPlatform(sink.controller.stream);
      final rebuilt = _DelayedTotpHost(
        platform: dropPlatform,
        observeSystemEvents: true,
        observeFileDrops: true,
        attachUiFn: (_) => const Stream.empty(),
        takeUiBootstrapFn: (_) => UiBootstrapView(
          stateSeq: BigInt.zero,
          pendingNotices: const [],
          isReattach: false,
        ),
        detachUiFn: (_) {},
      )..pendingReads.addAll(pending);
      delayedHost = rebuilt;
      addTearDown(rebuilt.dispose);
      if (prevRequest != null) {
        api.totpRequest = (s) {
          final r = prevRequest(s);
          rebuilt.expectRead = true;
          return r;
        };
      }
      if (prevDrop != null) {
        api.totpDrop = (c) {
          final r = prevDrop(c);
          rebuilt.expectRead = true;
          return r;
        };
      }
    }
    await mountWorkspace(
      t,
      api,
      size: size,
      textScale: textScale,
      inputPlatform: inputPlatform,
      host: delayedHost,
    );
    if (api.current == null) {
      await tapWorkspace(t, 'entry-synthetic');
      await tapWorkspace(t, 'workspace-edit-entry');
    }
    await t.scrollUntilVisible(
      workspaceKey('workspace-draft-totp'),
      180,
      scrollable: find
          .descendant(
            of: workspaceKey('workspace-draft-editor'),
            matching: find.byType(Scrollable),
          )
          .first,
    );
    await t.pumpAndSettle();
    await tapWorkspace(t, 'workspace-draft-totp');
    return sink;
  }

  Future<void> pasteShortcut(WidgetTester t) async {
    await t.sendKeyDownEvent(LogicalKeyboardKey.metaLeft);
    await t.sendKeyEvent(LogicalKeyboardKey.keyV);
    await t.sendKeyUpEvent(LogicalKeyboardKey.metaLeft);
    await t.pumpAndSettle();
  }

  CommandResultView imageRead(BigInt token) => CommandResultView(
    stateSeq: BigInt.zero,
    changed: false,
    events: const [],
  );

  void delayedReads(
    Map<BigInt, Completer<CommandResultView>> reports, {
    bool nativeDrops = false,
  }) {
    final hostInstance = _DelayedTotpHost(
      observeSystemEvents: nativeDrops,
      observeFileDrops: nativeDrops,
      attachUiFn: nativeDrops ? (_) => const Stream.empty() : null,
      takeUiBootstrapFn: nativeDrops
          ? (_) => UiBootstrapView(
              stateSeq: BigInt.zero,
              pendingNotices: const [],
              isReattach: false,
            )
          : null,
      detachUiFn: nativeDrops ? (_) {} : null,
    );
    hostInstance.pendingReads.addAll(reports.values);
    delayedHost = hostInstance;
    addTearDown(hostInstance.dispose);
    final tokens = reports.keys.iterator;
    api.totpRequest = (_) {
      expect(tokens.moveNext(), isTrue);
      hostInstance.expectRead = true;
      return imageRead(tokens.current);
    };
  }

  for (final (key, source) in [
    ('workspace-totp-dropzone', TotpSetupSourceView.pickImage),
    ('workspace-totp-paste', TotpSetupSourceView.clipboardImage),
    ('workspace-totp-screen', TotpSetupSourceView.screenCapture),
  ]) {
    testWidgets('W-01 $key 提交原会话和草稿修订', (t) async {
      await openSetup(t);
      await tapWorkspace(t, key);
      expect(api.totpRequests, [
        (
          source: source,
          session: 'fixture-session',
          revision: 'fixture-revision-0',
          displayId: null,
        ),
      ]);
      expect(api.totpConfirmations, isEmpty);
      expect(api.updates, isEmpty);
      await tapWorkspace(t, 'workspace-totp-close');
    });
  }

  for (final (key, source) in [
    ('workspace-totp-mobile-scan', TotpSetupSourceView.cameraImage),
    ('workspace-totp-mobile-album', TotpSetupSourceView.photoImage),
    ('workspace-totp-paste', TotpSetupSourceView.clipboardImage),
  ]) {
    testWidgets('Android $key 提交原会话和草稿修订', (t) async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      addTearDown(() => debugDefaultTargetPlatformOverride = null);
      await openSetup(
        t,
        size: const Size(390, 844),
        inputPlatform: TargetPlatform.android,
      );
      await tapWorkspace(t, key);
      expect(api.totpRequests, [
        (
          source: source,
          session: 'fixture-session',
          revision: 'fixture-revision-0',
          displayId: null,
        ),
      ]);
      expect(api.totpConfirmations, isEmpty);
      expect(api.updates, isEmpty);
      expect(workspaceKey('workspace-totp-close'), findsOneWidget);
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
    });
  }

  for (final (platform, shortcut) in [
    (TargetPlatform.macOS, '⌘V'),
    (TargetPlatform.windows, 'Ctrl+V'),
    (TargetPlatform.linux, 'Ctrl+V'),
  ]) {
    testWidgets('桌面剪贴板快捷键与 $platform 一致', (t) async {
      await openSetup(t, inputPlatform: platform);
      expect(
        t.widget<KButton>(workspaceKey('workspace-totp-paste')).label,
        '读取剪贴板（$shortcut）',
      );
      await tapWorkspace(t, 'workspace-totp-paste');
      expect(
        api.totpRequests.single.source,
        TotpSetupSourceView.clipboardImage,
      );
      expect(api.totpConfirmations, isEmpty);
      await tapWorkspace(t, 'workspace-totp-close');
    });
  }

  for (final (key, source, message, platform) in [
    (
      'workspace-totp-paste',
      TotpSetupSourceView.clipboardImage,
      '正在读取剪贴板…',
      TargetPlatform.macOS,
    ),
    (
      'workspace-totp-screen',
      TotpSetupSourceView.screenCapture,
      '正在扫描屏幕…',
      TargetPlatform.macOS,
    ),
    (
      'workspace-totp-dropzone',
      TotpSetupSourceView.pickImage,
      '正在读取图片…',
      TargetPlatform.macOS,
    ),
    (
      'workspace-totp-mobile-scan',
      TotpSetupSourceView.cameraImage,
      '正在扫描二维码…',
      TargetPlatform.android,
    ),
    (
      'workspace-totp-mobile-album',
      TotpSetupSourceView.photoImage,
      '正在读取图片…',
      TargetPlatform.android,
    ),
  ]) {
    testWidgets('读取 $source 显示忙碌反馈并可取消', (t) async {
      final pending = Completer<CommandResultView>();
      delayedReads({candidateA: pending});
      await openSetup(
        t,
        size: platform == TargetPlatform.android
            ? const Size(390, 844)
            : const Size(1280, 1000),
        inputPlatform: platform,
      );
      await tapWorkspace(t, key);
      expect(api.totpRequests.single.source, source);
      expect(find.text(message), findsOneWidget);
      expect(workspaceKey('workspace-totp-reading-spinner'), findsOneWidget);
      await tapWorkspace(t, 'workspace-totp-cancel-read');
      expect(api.totpCancellations, ['fixture-session']);
      expect(workspaceKey('workspace-totp-reading-spinner'), findsNothing);
      pending.complete(totpReply(const TotpSetupStatusView.cancelled()));
      await t.pumpAndSettle();
      expect(api.totpConfirmations, isEmpty);
      expect(workspaceKey('workspace-totp-preview'), findsNothing);
      await t.binding.handlePopRoute();
      await t.pumpAndSettle();
    });
  }

  testWidgets('W-01 Command V 只提交剪贴板图片意图', (t) async {
    await openSetup(t);
    await pasteShortcut(t);
    expect(api.totpRequests, [
      (
        source: TotpSetupSourceView.clipboardImage,
        session: 'fixture-session',
        revision: 'fixture-revision-0',
        displayId: null,
      ),
    ]);
    expect(api.totpManualRequests, isEmpty);
    expect(api.updates, isEmpty);
    await tapWorkspace(t, 'workspace-totp-close');
  });

  testWidgets('W-01 窗口拖入在设置作用域处理，关闭后回到默认作用域', (t) async {
    api.totpDrop = (_) => totpReply(
      TotpSetupStatusView.preview(
        preview: totpPreview(
          candidate: candidateA,
          source: TotpSetupSourceView.dropImage,
        ),
      ),
    );
    final sink = await openSetup(t, nativeDrops: true);
    sink!.success({'event': 'fileDropped', 'handle': 'synthetic-image'});
    await t.pumpAndSettle();
    await host(t).drain();
    expect(api.totpDrops, [
      (
        handle: 'synthetic-image',
        context: const DropContextView.totpSetup(
          session: 'fixture-session',
          revision: 'fixture-revision-0',
        ),
      ),
    ]);
    await tapWorkspace(t, 'workspace-totp-confirm');
    expect(api.totpConfirmations.single.candidate, candidateA);
    api.totpDrop = (_) => unchanged;
    sink.success({'event': 'fileDropped', 'handle': 'after-close'});
    await t.pumpAndSettle();
    await host(t).drain();
    expect(api.totpDrops.last, (handle: 'after-close', context: null));
  });

  testWidgets('W-01 手动输入先预览，再用不透明候选提交', (t) async {
    await openSetup(t);
    await tapWorkspace(t, 'workspace-totp-manual');
    await t.enterText(input(), 'synthetic-manual-input');
    await t.pump();
    await tapWorkspace(t, 'workspace-totp-manual-preview');
    expect(api.totpManualRequests, [
      (
        session: 'fixture-session',
        revision: 'fixture-revision-0',
        input: 'synthetic-manual-input',
      ),
    ]);
    expect(api.totpConfirmations, isEmpty);
    expect(api.current!.hasTotp, isFalse);
    await tapWorkspace(t, 'workspace-totp-confirm');
    expect(api.totpConfirmations, [
      (
        session: 'fixture-session',
        revision: 'fixture-revision-0',
        operation: BigInt.one,
        candidate: candidateA,
      ),
    ]);
    expect(api.current!.hasTotp, isTrue);
    expect(api.updates, isEmpty);
  });

  testWidgets('W-02 读取期间不重复提交，取消后归还来源焦点', (t) async {
    final pending = Completer<CommandResultView>();
    delayedReads({candidateA: pending});
    await openSetup(t);
    await tapWorkspace(t, 'workspace-totp-paste');
    await t.tap(workspaceKey('workspace-totp-paste'));
    await t.tap(workspaceKey('workspace-totp-screen'));
    await pasteShortcut(t);
    expect(api.totpRequests, hasLength(1));
    expect(api.totpConfirmations, isEmpty);
    await tapWorkspace(t, 'workspace-totp-cancel-read');
    expect(api.totpCancellations, ['fixture-session']);
    final paste = t.widget<KButton>(workspaceKey('workspace-totp-paste'));
    expect(paste.onPressed, isNotNull);
    expect(paste.focusNode!.hasPrimaryFocus, isTrue);
    pending.complete(totpReply(const TotpSetupStatusView.cancelled()));
    await t.pumpAndSettle();
    expect(api.totpConfirmations, isEmpty);
    expect(workspaceKey('workspace-totp-preview'), findsNothing);
    await tapWorkspace(t, 'workspace-totp-close');
  });

  testWidgets('W-02 忙碌拖入不替换原读取任务', (t) async {
    final pending = Completer<CommandResultView>();
    delayedReads({candidateA: pending}, nativeDrops: true);
    api.totpDrop = (_) => totpReply(
      TotpSetupStatusView.preview(
        preview: totpPreview(
          candidate: candidateB,
          source: TotpSetupSourceView.dropImage,
        ),
      ),
    );
    final sink = await openSetup(t, nativeDrops: true);
    await tapWorkspace(t, 'workspace-totp-paste');
    sink!.success({'event': 'fileDropped', 'handle': 'busy-image'});
    await t.pumpAndSettle();
    expect(api.totpDrops, hasLength(1));
    expect(workspaceKey('workspace-totp-preview'), findsNothing);
    pending.complete(
      totpReply(
        TotpSetupStatusView.preview(
          preview: totpPreview(
            candidate: candidateA,
            source: TotpSetupSourceView.clipboardImage,
          ),
        ),
      ),
    );
    await t.pumpAndSettle();
    await tapWorkspace(t, 'workspace-totp-confirm');
    expect(api.totpConfirmations.single.candidate, candidateA);
  });

  testWidgets('W-02 单次识别失败只显示弹窗内 KNotice，不弹浮层 Toast，保留来源操作可用', (t) async {
    const failure = TotpSetupStatusView.failed(
      source: TotpSetupSourceView.clipboardImage,
      error: TotpSetupErrorView.multipleQrCodes,
    );
    api.totpRequest = (_) => CommandResultView(
      stateSeq: BigInt.zero,
      changed: false,
      events: [
        EventView.totpSetup(status: failure),
        EventView.totpSetup(status: failure),
      ],
    );
    await openSetup(t);
    await tapWorkspace(t, 'workspace-totp-paste');
    expect(find.byType(KStatusToast), findsNothing);
    expect(workspaceKey('workspace-totp-inline-error'), findsOneWidget);
    expect(
      t.widget<KNotice>(workspaceKey('workspace-totp-inline-error')).tone,
      KNoticeTone.error,
    );
    expect(
      t.widget<KButton>(workspaceKey('workspace-totp-screen')).onPressed,
      isNotNull,
    );
    expect(api.totpConfirmations, isEmpty);
    await tapWorkspace(t, 'workspace-totp-close');
    expect(find.byType(KStatusToast), findsNothing);
    await t.pumpWidget(const SizedBox.shrink());
  });

  testWidgets('W-02 屏幕权限失败使用橙色卡，保留其他来源操作', (t) async {
    api.totpRequest = (_) => totpReply(
      const TotpSetupStatusView.failed(
        source: TotpSetupSourceView.screenCapture,
        error: TotpSetupErrorView.screenPermissionDenied,
      ),
    );
    await openSetup(t);
    await tapWorkspace(t, 'workspace-totp-screen');
    final card = workspaceKey('workspace-totp-permission');
    expect(t.widget<KNotice>(card).tone, KNoticeTone.warning);
    final box = find
        .descendant(of: card, matching: find.byType(DecoratedBox))
        .first;
    final decoration = t.widget<DecoratedBox>(box).decoration as BoxDecoration;
    final colors = KUi.of(t.element(card)).colors;
    expect(decoration.color, colors.orangeC);
    expect(find.byType(KStatusToast), findsNothing);
    expect(
      t.widget<KButton>(workspaceKey('workspace-totp-paste')).onPressed,
      isNotNull,
    );
    await tapWorkspace(t, 'workspace-totp-reselect');
    expect(card, findsNothing);
    expect(api.totpCancellations, ['fixture-session']);
    await tapWorkspace(t, 'workspace-totp-close');
  });

  testWidgets('W-02 手动错误在输入内显示并保留输入和焦点', (t) async {
    api.totpManualPreview = () => throw TotpSetupErrorView.invalidConfig;
    await openSetup(t);
    await tapWorkspace(t, 'workspace-totp-manual');
    await t.enterText(input(), 'synthetic-invalid');
    await t.pump();
    await tapWorkspace(t, 'workspace-totp-manual-preview');
    final edit = t.widget<EditableText>(input());
    expect(edit.controller.text, 'synthetic-invalid');
    expect(edit.focusNode.hasFocus, isTrue);
    final field = find.ancestor(of: input(), matching: find.byType(KField));
    expect(t.widget<KField>(field).error, isNotNull);
    expect(find.byType(KStatusToast), findsNothing);
    expect(api.totpConfirmations, isEmpty);
    await tapWorkspace(t, 'workspace-totp-close');
    final origin = t.widget<KButton>(workspaceKey('workspace-draft-totp'));
    expect(origin.focusNode!.hasPrimaryFocus, isTrue);
    expect(api.totpCancellations.last, 'fixture-session');
  });

  for (final (label, close, changeRevision) in [
    ('取消后重读相同修订', false, false),
    ('关闭后重开相同修订', true, false),
    ('关闭后更改草稿修订', true, true),
  ]) {
    testWidgets('W-03 $label 时旧任务不能呈现或提交候选', (t) async {
      final first = Completer<CommandResultView>();
      final second = Completer<CommandResultView>();
      delayedReads({candidateA: first, candidateB: second});
      await openSetup(t);
      await tapWorkspace(t, 'workspace-totp-paste');
      await tapWorkspace(
        t,
        close ? 'workspace-totp-close' : 'workspace-totp-cancel-read',
      );
      if (changeRevision) {
        await t.enterText(
          find.descendant(
            of: workspaceKey('workspace-draft-title'),
            matching: find.byType(EditableText),
          ),
          'synthetic-new-title',
        );
        await t.pumpAndSettle();
      }
      if (close) await tapWorkspace(t, 'workspace-draft-totp');
      final expectedRevision = api.current!.revision;
      await tapWorkspace(t, 'workspace-totp-paste');
      first.complete(
        totpReply(
          TotpSetupStatusView.preview(
            preview: totpPreview(candidate: candidateA, code: '111111'),
          ),
        ),
      );
      await t.pumpAndSettle();
      expect(workspaceKey('workspace-totp-preview'), findsNothing);
      expect(api.totpConfirmations, isEmpty);
      second.complete(
        totpReply(
          TotpSetupStatusView.preview(
            preview: totpPreview(candidate: candidateB, code: '222222'),
          ),
        ),
      );
      await t.pumpAndSettle();
      expect(
        t.widget<Text>(workspaceKey('workspace-totp-code')).data,
        '222 222',
      );
      await tapWorkspace(t, 'workspace-totp-confirm');
      expect(api.totpConfirmations.single.candidate, candidateB);
      expect(api.totpConfirmations.single.revision, expectedRevision);
      expect(api.totpRequests, hasLength(2));
      if (changeRevision) {
        expect(api.totpRequests.first.revision, isNot(expectedRevision));
        expect(api.totpRequests.last.revision, expectedRevision);
      }
    });
  }

  for (final closeImmediately in [false, true]) {
    testWidgets('W-03 拖入立即${closeImmediately ? '关闭' : '取消'}时先受理拖入，重开可读取 B', (
      t,
    ) async {
      final first = Completer<CommandResultView>();
      final second = Completer<CommandResultView>();
      final hostInstance = _DelayedTotpHost(
        observeSystemEvents: true,
        observeFileDrops: true,
        attachUiFn: (_) => const Stream.empty(),
        takeUiBootstrapFn: (_) => UiBootstrapView(
          stateSeq: BigInt.zero,
          pendingNotices: const [],
          isReattach: false,
        ),
        detachUiFn: (_) {},
      );
      hostInstance.pendingReads.addAll([first, second]);
      delayedHost = hostInstance;
      addTearDown(hostInstance.dispose);
      api.totpDrop = (_) {
        hostInstance.expectRead = true;
        return imageRead(candidateA);
      };
      api.totpRequest = (_) {
        hostInstance.expectRead = true;
        return imageRead(candidateB);
      };
      final sink = await openSetup(t, nativeDrops: true);
      api.totpOrder.clear();
      sink!.success({'event': 'fileDropped', 'handle': 'ordered-image'});
      await t.pump();
      if (!closeImmediately) await t.pump();
      await t.tap(
        workspaceKey(
          closeImmediately
              ? 'workspace-totp-close'
              : 'workspace-totp-cancel-read',
        ),
      );
      await t.pumpAndSettle();
      expect(api.totpOrder, ['drop/ordered-image', 'cancel/fixture-session']);
      if (!closeImmediately) await tapWorkspace(t, 'workspace-totp-close');
      await tapWorkspace(t, 'workspace-draft-totp');
      await tapWorkspace(t, 'workspace-totp-paste');
      expect(api.totpRequests, [
        (
          source: TotpSetupSourceView.clipboardImage,
          session: 'fixture-session',
          revision: 'fixture-revision-0',
          displayId: null,
        ),
      ]);
      expect(api.totpOrder, [
        'drop/ordered-image',
        'cancel/fixture-session',
        if (!closeImmediately) 'cancel/fixture-session',
        'begin/clipboardImage',
      ]);
      first.complete(
        totpReply(
          TotpSetupStatusView.preview(
            preview: totpPreview(candidate: candidateA, code: '111111'),
          ),
        ),
      );
      await t.pumpAndSettle();
      expect(workspaceKey('workspace-totp-preview'), findsNothing);
      expect(api.totpConfirmations, isEmpty);
      second.complete(
        totpReply(
          TotpSetupStatusView.preview(
            preview: totpPreview(candidate: candidateB, code: '222222'),
          ),
        ),
      );
      await t.pumpAndSettle();
      await tapWorkspace(t, 'workspace-totp-confirm');
      expect(api.totpConfirmations.single.candidate, candidateB);
    });
  }

  testWidgets('W-03 其他宿主任务的事件不能呈现设置候选', (t) async {
    await openSetup(t);
    await host(t).run(
      totpReply(
        TotpSetupStatusView.preview(
          preview: totpPreview(candidate: candidateA),
        ),
      ),
    );
    await t.pumpAndSettle();
    expect(workspaceKey('workspace-totp-preview'), findsNothing);
    expect(api.totpConfirmations, isEmpty);
    await tapWorkspace(t, 'workspace-totp-close');
  });

  for (final size in [
    const Size(320, 844),
    const Size(320, 480),
    const Size(760, 480),
  ]) {
    testWidgets('W-08 ${size.width}×${size.height} 放大字号长预览仍可提交', (t) async {
      api.totpManualPreview = () => totpPreview(
        issuer: List.filled(8, 'Synthetic issuer ').join(),
        account:
            '${List.filled(8, 'long-synthetic-account-').join()}@example.invalid',
      );
      await openSetup(t, size: size, textScale: 1.3);
      await tapWorkspace(t, 'workspace-totp-manual');
      await t.enterText(input(), 'synthetic-manual-input');
      await t.pump();
      await tapWorkspace(t, 'workspace-totp-manual-preview');
      final confirm = workspaceKey('workspace-totp-confirm');
      await t.ensureVisible(confirm);
      await t.pumpAndSettle();
      expect(confirm.hitTestable(), findsOneWidget);
      final action = t.getRect(confirm);
      expect(action.left, greaterThanOrEqualTo(0));
      expect(action.right, lessThanOrEqualTo(size.width));
      expect(action.top, greaterThanOrEqualTo(0));
      expect(action.bottom, lessThanOrEqualTo(size.height));
      expect(t.takeException(), isNull);
      await t.tap(confirm);
      await t.pumpAndSettle();
      expect(api.totpConfirmations.single.candidate, candidateA);
    });
  }

  testWidgets('W-08 过期和前台恢复只请求 Rust 刷新原候选', (t) async {
    api.totpManualPreview = () => totpPreview(
      candidate: candidateA,
      validUntilMs: DateTime.now().millisecondsSinceEpoch - 1000,
    );
    api.totpRefresh = (candidate) => totpPreview(
      candidate: candidate,
      code: api.totpRefreshes.length == 1 ? '654321' : '987654',
    );
    await openSetup(t);
    await tapWorkspace(t, 'workspace-totp-manual');
    await t.enterText(input(), 'synthetic-manual-input');
    await t.pump();
    await t.tap(workspaceKey('workspace-totp-manual-preview'));
    await t.pump();
    expect(t.widget<Text>(workspaceKey('workspace-totp-code')).data, '—');
    expect(
      t.widget<KButton>(workspaceKey('workspace-totp-confirm')).onPressed,
      isNotNull,
    );
    await t.pump(const Duration(seconds: 1));
    expect(api.totpRefreshes, [
      (
        session: 'fixture-session',
        revision: 'fixture-revision-0',
        candidate: candidateA,
      ),
    ]);
    expect(t.widget<Text>(workspaceKey('workspace-totp-code')).data, '654 321');
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await t.pump();
    t.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await t.pump();
    expect(api.totpRefreshes, hasLength(2));
    expect(api.totpRefreshes.last.candidate, candidateA);
    expect(t.widget<Text>(workspaceKey('workspace-totp-code')).data, '987 654');
    expect(api.totpManualRequests, hasLength(1));
    expect(api.totpConfirmations, isEmpty);
    await tapWorkspace(t, 'workspace-totp-close');
  });

  testWidgets('W-08 本地倒计时过期后点击确认交由 Core 返回类型化错误', (t) async {
    api.totpManualPreview = () => totpPreview(
      candidate: candidateA,
      validUntilMs: DateTime.now().millisecondsSinceEpoch - 1000,
    );
    api.totpConfirmation = (_) => throw TotpSetupErrorView.unrecognizedTotp;
    await openSetup(t);
    await tapWorkspace(t, 'workspace-totp-manual');
    await t.enterText(input(), 'synthetic-manual-input');
    await t.pump();
    await tapWorkspace(t, 'workspace-totp-manual-preview');
    expect(t.widget<Text>(workspaceKey('workspace-totp-code')).data, '—');
    final confirm = workspaceKey('workspace-totp-confirm');
    expect(t.widget<KButton>(confirm).onPressed, isNotNull);
    await t.tap(confirm);
    await t.pumpAndSettle();
    expect(api.totpConfirmations.single.candidate, candidateA);
    final field = find.ancestor(of: input(), matching: find.byType(KField));
    expect(t.widget<KField>(field).error, '验证码配置无效');
    await tapWorkspace(t, 'workspace-totp-close');
  });

  testWidgets('W-08 预览语义不包含原始密钥或配置链接', (t) async {
    final semantics = t.ensureSemantics();
    try {
      await openSetup(t);
      await tapWorkspace(t, 'workspace-totp-manual');
      const seed = 'JBSWY3DPEHPK3PXP';
      const uri = 'otpauth://totp/Synthetic:account?secret=$seed';
      await t.enterText(input(), uri);
      await t.pump();
      await tapWorkspace(t, 'workspace-totp-manual-preview');
      final tree = t
          .binding
          .renderViews
          .first
          .owner!
          .semanticsOwner!
          .rootSemanticsNode!
          .toStringDeep();
      expect(tree.contains(seed), isFalse);
      expect(tree.contains(uri), isFalse);
      expect(api.totpConfirmations, isEmpty);
      await tapWorkspace(t, 'workspace-totp-close');
    } finally {
      semantics.dispose();
    }
  });

  testWidgets(
    'TOTP _invalidate 将 host.run 与 toast.dismiss 移出 setState 与 didUpdateWidget 构建期并保持取消语义',
    (t) async {
      const failure = TotpSetupStatusView.failed(
        source: TotpSetupSourceView.clipboardImage,
        error: TotpSetupErrorView.multipleQrCodes,
      );
      api.totpRequest = (_) => CommandResultView(
        stateSeq: BigInt.zero,
        changed: false,
        events: [EventView.totpSetup(status: failure)],
      );
      final revision = ValueNotifier<String>('fixture-revision-0');
      addTearDown(revision.dispose);
      final host = _PhaseRecordingHost();
      addTearDown(host.dispose);

      await t.pumpWidget(
        MaterialApp(
          theme: keevaTheme(brightness: Brightness.light),
          home: Scaffold(
            body: ValueListenableBuilder<String>(
              valueListenable: revision,
              builder: (context, rev, _) => TotpSetupDialog(
                session: 'fixture-session',
                revision: rev,
                host: host,
                hasTotp: false,
                nextOperation: () => BigInt.one,
                onApplied: (_) {},
                onClose: () {},
              ),
            ),
          ),
        ),
      );
      await t.pumpAndSettle();

      // Show inline error notice, then advance revision to trigger didUpdateWidget while visible.
      await tapWorkspace(t, 'workspace-totp-paste');
      expect(find.byType(KStatusToast), findsNothing);
      expect(workspaceKey('workspace-totp-inline-error'), findsOneWidget);

      host.runPhases.clear();
      revision.value = 'fixture-revision-1';
      await t.pumpAndSettle();
      expect(t.takeException(), isNull);
      expect(find.byType(KStatusToast), findsNothing);
      expect(workspaceKey('workspace-totp-inline-error'), findsNothing);
      expect(api.totpCancellations, ['fixture-session']);
      expect(host.runPhases, isNotEmpty);
      expect(host.runPhases.last, isNot(SchedulerPhase.persistentCallbacks));

      // Show inline error again, then enter manual mode (_enterManual):
      // inline error must clear and Rust cancel must still execute cleanly.
      api.totpCancellations.clear();
      await tapWorkspace(t, 'workspace-totp-paste');
      expect(find.byType(KStatusToast), findsNothing);
      expect(workspaceKey('workspace-totp-inline-error'), findsOneWidget);

      await tapWorkspace(t, 'workspace-totp-manual');
      expect(t.takeException(), isNull);
      expect(find.byType(KStatusToast), findsNothing);
      expect(workspaceKey('workspace-totp-inline-error'), findsNothing);
      expect(
        find.byKey(const Key('workspace-draft-prompt-input')),
        findsOneWidget,
      );
      expect(api.totpCancellations, ['fixture-session']);
    },
  );
}
