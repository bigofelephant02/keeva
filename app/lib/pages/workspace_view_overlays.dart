import 'dart:async';

import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:material_ui/material_ui.dart';

import '../host/effect_host.dart';
import '../src/rust/api/workspace.dart';
import '../src/rust/api/workspace_structure.dart';
import '../theme/theme.dart';
import '../ui/ui.dart';
import 'password_generator.dart';
import 'shared/entry_visuals.dart';
import 'workspace_controller.dart';
import 'workspace_draft_editor.dart';
import 'workspace_media_requests.dart';
import 'workspace_navigation.dart';
import 'workspace_reader_media.dart';
import 'workspace_structure.dart';
import 'workspace_totp_setup.dart';

Widget buildWorkspaceShortcutsAndPopScope({
  required WorkspaceController controller,
  required GlobalKey<ScaffoldState> scaffoldKey,
  required GlobalKey<WorkspaceHistoryPanelState> historyPanelKey,
  required GlobalKey<WorkspaceStructureTaskState> structureKey,
  required bool compact,
  required bool single,
  bool menuShortcutsHandled = false,
  required VoidCallback onCloseReaderMedia,
  required VoidCallback onCancelDraft,
  required Widget child,
}) {
  final hasPanel = controller.hasPanel;
  final draft = controller.draft;
  final readerMedia = controller.readerMedia;
  final structure = controller.structureRequest;
  final undoBusy = controller.undoBusy;
  return CallbackShortcuts(
    bindings: {
      if (hasPanel || draft != null)
        const SingleActivator(
          LogicalKeyboardKey.escape,
        ): controller.generatorOpen
            ? () => controller.closeGenerator(compact: compact)
            : controller.totpSetupOpen
            ? () => controller.closeTotpSetup()
            : readerMedia != null
            ? onCloseReaderMedia
            : controller.tagSheet
            ? () => controller.closeTagSheet(compact: compact)
            : structure != null
            ? () => structureKey.currentState?.cancel()
            : onCancelDraft,
      if (!menuShortcutsHandled)
        const SingleActivator(LogicalKeyboardKey.keyF, control: true): () =>
            unawaited(controller.find()),
    },
    child: PopScope<Object?>(
      canPop:
          !hasPanel &&
          !undoBusy &&
          draft == null &&
          (!single || (!controller.showDetail && !controller.canAscend)),
      onPopInvokedWithResult: (popped, _) {
        if (popped) return;
        if (controller.generatorOpen) {
          controller.closeGenerator(compact: compact);
        } else if (controller.totpSetupOpen) {
          controller.closeTotpSetup();
        } else if (readerMedia != null) {
          if (historyPanelKey.currentState?.backToVersions() != true) {
            onCloseReaderMedia();
          }
        } else if (controller.tagSheet) {
          controller.closeTagSheet(compact: compact);
        } else if (structure != null) {
          structureKey.currentState?.cancel();
        } else if (draft != null) {
          onCancelDraft();
        } else if (single && (controller.showDetail || controller.canAscend)) {
          controller.back(
            isDrawerOpen: scaffoldKey.currentState?.isDrawerOpen ?? false,
          );
        }
      },
      child: child,
    ),
  );
}

Widget buildWorkspaceBannerColumn({
  required BuildContext context,
  required WorkspaceController controller,
  required Widget workspaceStack,
}) {
  final offlineCache =
      controller.start?.writeRestriction == WriteRestrictionView.offlineCache;
  final block = controller.saveBlock;
  final showSaveBlock = block != null && controller.draft == null;
  final hasBanner = showSaveBlock || offlineCache;
  final chrome = KWindowChrome.directionalPaddingOf(context);
  return LayoutBuilder(
    builder: (context, viewport) => Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (hasBanner)
          ConstrainedBox(
            constraints: BoxConstraints(maxHeight: viewport.maxHeight),
            child: SingleChildScrollView(
              primary: false,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (offlineCache)
                    Padding(
                      padding: EdgeInsetsDirectional.fromSTEB(
                        KSpace.md + chrome.start,
                        KWindowChrome.topBarSpacing(
                          context,
                          fallback: KSpace.md,
                        ),
                        KSpace.md + chrome.end,
                        0,
                      ),
                      child: const KOfflineCacheBanner(
                        key: Key('offline-banner'),
                      ),
                    ),
                  if (showSaveBlock) ...[
                    if (chrome.top > 0)
                      SizedBox(
                        height: chrome.top,
                        child: const KWindowDragArea(),
                      ),
                    Padding(
                      padding: EdgeInsetsDirectional.fromSTEB(
                        KSpace.md + chrome.start,
                        KWindowChrome.topBarSpacing(
                              context,
                              fallback: KSpace.md,
                            ) -
                            chrome.top,
                        KSpace.md + chrome.end,
                        0,
                      ),
                      child: SaveBlockBanner(
                        kind: block,
                        onReload: () => unawaited(controller.reloadLatest()),
                        busy: controller.reloading,
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        Expanded(
          child: hasBanner
              ? KWindowChrome.consume(top: true, child: workspaceStack)
              : workspaceStack,
        ),
      ],
    ),
  );
}

List<Widget> _buildReaderMediaLayers({
  required WorkspaceController controller,
  required ReaderMediaRequest readerMedia,
  required EffectHost host,
  required bool compact,
  required GlobalKey<WorkspaceHistoryPanelState> historyPanelKey,
  required VoidCallback onCloseReaderMedia,
}) => [
  KModalScrim(semanticsLabel: '关闭阅读面板', onDismiss: onCloseReaderMedia),
  switch (readerMedia) {
    ReadHistoryRequest request => WorkspaceHistoryPanel(
      key: historyPanelKey,
      request: request,
      session: controller.activeSession!,
      compact: compact,
      host: host,
      onClose: onCloseReaderMedia,
      canDelete: controller.canWrite && controller.selected?.recycled == false,
      onDeleted: controller.refreshSnapshot,
    ),
    ReadAttachmentRequest request => WorkspaceAttachmentPreview(
      request: request,
      session: controller.activeSession!,
      onClose: onCloseReaderMedia,
      onExport: (ctx) => exportWorkspaceAttachment(
        ctx,
        host: host,
        session: controller.activeSession!,
        entryId: request.entryId,
        attachmentId: request.attachment.id,
      ),
    ),
  },
];

List<Widget> _buildUndoBusyLayers(
  KUi ui,
  WorkspaceController controller,
  bool compact,
) => [
  const KModalScrim(dismissible: false),
  KDialogShell(
    key: const Key('workspace-undo-saving'),
    title: controller.undoDirection == StructureUndoDirectionView.redo
        ? '正在重做…'
        : '正在撤销…',
    compact: compact,
    showClose: false,
    child: Row(
      spacing: KSpace.sm,
      children: [
        const KSpinner(key: Key('workspace-undo-saving-spinner')),
        Expanded(
          child: Text(
            '请稍候',
            style: ui.style(ui.type.caption, color: ui.colors.onSurfaceVariant),
          ),
        ),
      ],
    ),
  ),
];

List<Widget> _buildGeneratorLayers({
  required WorkspaceController controller,
  required EffectHost host,
  required bool compact,
  required GlobalKey<WorkspaceDraftEditorState> editorKey,
}) => [
  KModalScrim(
    semanticsLabel: '关闭密码生成器',
    onDismiss: () => controller.closeGenerator(compact: compact),
  ),
  PasswordGeneratorPanel(
    session: controller.activeSession!,
    host: host,
    compact: compact,
    onClose: () => controller.closeGenerator(compact: compact),
    onUse: controller.draft == null
        ? null
        : (candidate) {
            if (editorKey.currentState?.fillPassword(candidate) ?? false) {
              controller.closeGenerator(compact: compact);
            }
          },
  ),
];

Widget buildWorkspaceOverlayStack({
  required KUi ui,
  required WorkspaceController controller,
  required EffectHost host,
  required bool compact,
  required GlobalKey<WorkspaceHistoryPanelState> historyPanelKey,
  required GlobalKey<WorkspaceStructureTaskState> structureKey,
  required GlobalKey<WorkspaceDraftEditorState> editorKey,
  required VoidCallback onCloseReaderMedia,
  required Widget scaffoldChild,
}) {
  final blocked = controller.hasPanel || controller.undoBusy;
  final readerMedia = controller.readerMedia;
  final structure = controller.structureRequest;
  return Stack(
    fit: StackFit.expand,
    children: [
      ExcludeFocus(
        excluding: blocked,
        child: ExcludeSemantics(excluding: blocked, child: scaffoldChild),
      ),
      if (readerMedia != null)
        ..._buildReaderMediaLayers(
          controller: controller,
          readerMedia: readerMedia,
          host: host,
          compact: compact,
          historyPanelKey: historyPanelKey,
          onCloseReaderMedia: onCloseReaderMedia,
        ),
      if (controller.undoBusy) ..._buildUndoBusyLayers(ui, controller, compact),
      if (structure != null) ...[
        KModalScrim(
          dismissible: switch (structure.intent.kind) {
            StructureIntentKindView.remove ||
            StructureIntentKindView.emptyRecycle => false,
            _ => true,
          },
          semanticsLabel: '取消操作',
          onDismiss: () => structureKey.currentState?.cancel(),
        ),
        WorkspaceStructureTask(
          key: structureKey,
          request: structure,
          session: controller.activeSession!,
          compact: compact,
          host: host,
          onClose: controller.closeStructure,
          onSaved: controller.structureSaved,
        ),
      ],
      if (controller.generatorOpen)
        ..._buildGeneratorLayers(
          controller: controller,
          host: host,
          compact: compact,
          editorKey: editorKey,
        ),
      if (controller.totpSetupOpen && controller.activeSession != null) ...[
        KModalScrim(
          semanticsLabel: '关闭添加验证码',
          onDismiss: () => controller.closeTotpSetup(),
        ),
        TotpSetupDialog(
          session: controller.activeSession!,
          revision: null,
          host: host,
          hasTotp: false,
          onApplied: controller.openDraftFromTotp,
          onClose: () => controller.closeTotpSetup(),
        ),
      ],
      if (controller.tagSheet) ...[
        KModalScrim(
          semanticsLabel: '关闭标签筛选',
          onDismiss: () => controller.closeTagSheet(compact: compact),
        ),
        WorkspaceTagSheet(
          tags: controller.tags,
          scope: controller.scope,
          onClose: () => controller.closeTagSheet(compact: compact),
          onPick: controller.pickTag,
        ),
      ],
    ],
  );
}
