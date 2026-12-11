import 'package:material_ui/material_ui.dart';

import 'workspace_reader_media.dart';
import 'workspace_structure.dart';

/// Restores focus to [node] on the next frame when the controller is still alive.
void restoreWorkspaceFocus(
  FocusNode? node, {
  required bool Function() isDisposed,
  bool requireContext = true,
}) {
  WidgetsBinding.instance.addPostFrameCallback((_) {
    if (isDisposed() || node == null) return;
    if (!requireContext || node.context != null) {
      node.requestFocus();
    }
  });
}

/// Manages exclusive workspace task overlays and restores trigger focus on close.
class WorkspacePanelCoordinator {
  bool tagSheet = false;
  bool generatorOpen = false;
  ReaderMediaRequest? readerMedia;
  StructureRequest? structureRequest;
  FocusNode? _structureOrigin;
  FocusNode? _draftGeneratorOrigin;
  VoidCallback? _dismissVaultInfo;

  bool get hasPanel =>
      tagSheet ||
      generatorOpen ||
      readerMedia != null ||
      structureRequest != null;

  bool get hasVaultInfo => _dismissVaultInfo != null;

  void openTagSheet() {
    tagSheet = true;
  }

  void closeTagSheet() {
    tagSheet = false;
  }

  void openGenerator() {
    generatorOpen = true;
  }

  void openDraftGenerator(FocusNode origin) {
    _draftGeneratorOrigin = origin;
    generatorOpen = true;
  }

  FocusNode closeGenerator({
    required bool compact,
    required FocusNode drawerFocus,
    required FocusNode generatorFocus,
  }) {
    final origin = _draftGeneratorOrigin;
    _draftGeneratorOrigin = null;
    generatorOpen = false;
    return origin ?? (compact ? drawerFocus : generatorFocus);
  }

  void openReaderMedia(ReaderMediaRequest request) {
    readerMedia = request;
  }

  FocusNode? closeReaderMedia() {
    final origin = readerMedia?.origin;
    readerMedia = null;
    return origin;
  }

  void openStructure(StructureRequest request) {
    _structureOrigin = FocusManager.instance.primaryFocus;
    structureRequest = request;
  }

  FocusNode? closeStructure() {
    final origin = _structureOrigin;
    _structureOrigin = null;
    structureRequest = null;
    return origin;
  }

  bool updateVaultInfoVisibility(VoidCallback dismiss, bool visible) {
    if (!visible && _dismissVaultInfo != dismiss) return false;
    _dismissVaultInfo = visible ? dismiss : null;
    return true;
  }

  void dismissVaultInfo() => _dismissVaultInfo?.call();
}
