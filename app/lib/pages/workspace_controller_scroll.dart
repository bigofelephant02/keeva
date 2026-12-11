import 'dart:async';

import 'package:material_ui/material_ui.dart';

import '../src/rust/api/workspace.dart';
import 'workspace_models.dart';

/// Jumps [scrollController] to [offset] on the next frame if still mounted.
void jumpWorkspaceListScroll({
  required ScrollController scrollController,
  required double offset,
  required bool Function() isDisposed,
}) {
  WidgetsBinding.instance.addPostFrameCallback((_) {
    if (isDisposed() || !scrollController.hasClients) return;
    final position = scrollController.position;
    position.jumpTo(offset.clamp(0.0, position.maxScrollExtent));
  });
}

/// Reveals [entryId] in the workspace list using at most one offset jump.
void revealWorkspaceSavedEntry({
  required String entryId,
  required BrowsePageView? results,
  required String? Function() currentSavedEntryId,
  required String? Function() currentSelectedId,
  required ScrollController scrollController,
  required GlobalKey savedEntryKey,
  required ValueChanged<double> onOffsetChanged,
  required bool Function() isDisposed,
}) {
  final targetIndex = savedEntryListIndex(results, entryId);
  if (targetIndex == null) {
    onOffsetChanged(0);
    jumpWorkspaceListScroll(
      scrollController: scrollController,
      offset: 0,
      isDisposed: isDisposed,
    );
    return;
  }

  bool isActiveTarget() =>
      !isDisposed() &&
      currentSavedEntryId() == entryId &&
      currentSelectedId() == entryId &&
      scrollController.hasClients;

  WidgetsBinding.instance.addPostFrameCallback((_) {
    if (!isActiveTarget()) return;
    final target = savedEntryKey.currentContext;
    if (target != null) {
      unawaited(Scrollable.ensureVisible(target, alignment: 0.5));
      return;
    }
    final totalItems =
        (results?.groups.length ?? 0) + (results?.entries.length ?? 0);
    final position = scrollController.position;
    final offset = savedEntryScrollOffset(
      itemIndex: targetIndex,
      itemCount: totalItems,
      viewportDimension: position.viewportDimension,
      maxScrollExtent: position.maxScrollExtent,
    );
    onOffsetChanged(offset);
    position.jumpTo(offset);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!isActiveTarget()) return;
      final builtTarget = savedEntryKey.currentContext;
      if (builtTarget != null) {
        unawaited(Scrollable.ensureVisible(builtTarget, alignment: 0.5));
      }
    });
  });
}
