import 'app_settings_navigation.dart';
import 'workspace_library_settings_views.dart';

/// Guards closing or popping the settings route against duplicate requests.
class SettingsRouteLeaveGuard {
  bool _leaving = false;

  bool get isLeaving => _leaving;

  static bool canPopRoute({
    required bool detailOnly,
    required bool busy,
    required bool routeCanPop,
  }) => !detailOnly && !busy && !routeCanPop;

  Future<bool> leave({
    required bool routeCanPop,
    required bool Function() canRequestClose,
    required Future<bool> Function() requestClose,
  }) async {
    if (_leaving || !routeCanPop || !canRequestClose()) return false;
    _leaving = true;
    try {
      return await requestClose();
    } finally {
      _leaving = false;
    }
  }
}

/// Computes responsive navigation/detail state transitions on breakpoint changes.
({
  SettingsCategory selected,
  LibrarySettingsSection? librarySection,
  bool compactDetail,
  bool focusNav,
  bool focusDetailHeading,
})
syncSettingsLayout({
  required bool compact,
  required bool? wasCompact,
  required SettingsCategory selected,
  required LibrarySettingsSection? librarySection,
  required bool compactDetail,
  required bool navHasFocus,
  required bool detailHeadingHasFocus,
  required bool backHasFocus,
}) {
  var nextSelected = selected;
  var nextSection = librarySection;
  var nextCompactDetail = compactDetail;
  var focusNav = false;
  var focusDetailHeading = false;
  if (compact && wasCompact != null) {
    if (nextSelected == SettingsCategory.security) {
      nextCompactDetail = false;
      if (detailHeadingHasFocus) focusNav = true;
    } else {
      nextCompactDetail = true;
      if (navHasFocus) focusDetailHeading = true;
    }
  } else if (!compact && backHasFocus) {
    focusNav = true;
  }
  return (
    selected: nextSelected,
    librarySection: nextSection,
    compactDetail: nextCompactDetail,
    focusNav: focusNav,
    focusDetailHeading: focusDetailHeading,
  );
}

/// Computes next selection state when opening a category on compact or wide layout.
({
  SettingsCategory selected,
  LibrarySettingsSection? librarySection,
  bool compactDetail,
})
resolveSettingsCategoryOpen({
  required SettingsCategory category,
  required LibrarySettingsSection? currentSection,
  required bool compact,
}) {
  final inlineOnHome = compact && category == SettingsCategory.security;
  return (
    selected: category,
    librarySection: category.section ?? currentSection,
    compactDetail: !inlineOnHome,
  );
}
