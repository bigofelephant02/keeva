/// Narrow UI command and state port exposed by the workspace to `AppShell`.
abstract interface class WorkspaceMenuPort {
  bool get suppressesCopyToast;
  bool get hasUnsubmittedInput;
  bool get isMenuModal;
  bool get isMenuBusy;
  String? get activeSession;
  String? get selectedEntryId;
  String? get activeGroupId;
  bool get isInRecycle;

  void beginNewEntry();
  void editSelectedEntry();
  void recycleSelectedEntry();
  Future<void> saveActiveDraft();
  void findInEntries();
  void toggleSidebar();
  void runEditHistory({required bool redo});
}
