import 'package:material_ui/material_ui.dart';

import 'workspace_reader_media.dart';
import 'workspace_structure.dart';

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

class WorkspacePanelCoordinator {
  bool tagSheet = false;
  bool generatorOpen = false;
  bool totpSetupOpen = false;
  ReaderMediaRequest? readerMedia;
  StructureRequest? structureRequest;
  FocusNode? _structureOrigin;
  FocusNode? _draftGeneratorOrigin;
  VoidCallback? _dismissVaultInfo;

  bool get hasPanel =>
      tagSheet ||
      generatorOpen ||
      totpSetupOpen ||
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

  void openTotpSetup() {
    totpSetupOpen = true;
  }

  void closeTotpSetup() {
    totpSetupOpen = false;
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
