#ifndef RUNNER_TRAY_ICON_H_
#define RUNNER_TRAY_ICON_H_

#include <windows.h>

#include <cstddef>
#include <functional>
#include <optional>
#include <string>
#include <string_view>
#include <vector>

namespace keelune::win {

struct TrayAction {
  std::string id;
  std::string title;
  bool enabled = false;
  std::string reference;
  bool separator_before = false;

  bool operator==(const TrayAction& other) const {
    return id == other.id && title == other.title && enabled == other.enabled &&
           reference == other.reference && separator_before == other.separator_before;
  }
};

struct TrayItemPresentation {
  std::string header;
  std::vector<TrayAction> actions;
  std::string primary_reference;

  bool IsValid() const;
  std::optional<std::string> EnabledReferenceForIndex(size_t index) const;

  bool operator==(const TrayItemPresentation& other) const {
    return header == other.header && actions == other.actions &&
           primary_reference == other.primary_reference;
  }
};

std::wstring EscapeMenuAmpersands(std::wstring_view text);
std::wstring FormatTrayTooltip(std::wstring_view header);
HMENU CreateTrayPopupMenu(const TrayItemPresentation& presentation);
bool DispatchTrayPrimary(
    const TrayItemPresentation& presentation,
    UINT message,
    bool blocked,
    const std::function<void(const std::string&)>& on_select);

class TrayIconController {
 public:
  TrayIconController() = default;
  ~TrayIconController();

  TrayIconController(const TrayIconController&) = delete;
  TrayIconController& operator=(const TrayIconController&) = delete;

  void Attach(
      HWND hwnd,
      UINT callback_msg,
      std::function<void(const std::string&)> on_select,
      std::function<bool()> is_blocked);
  bool SetPresentation(std::optional<TrayItemPresentation> presentation);
  void Remove();
  void OnTaskbarCreated();
  void OnDpiChanged();
  void HandleTrayMessage(LPARAM lparam);

  UINT taskbar_created_message() const { return taskbar_created_msg_; }

 private:
  bool ApplyToShell();
  void RefreshIcon();
  void ReleaseIcon();

  HWND hwnd_ = nullptr;
  UINT callback_msg_ = 0;
  UINT taskbar_created_msg_ = 0;
  HICON icon_handle_ = nullptr;
  bool owns_icon_ = false;
  bool installed_ = false;
  bool menu_open_ = false;
  std::optional<TrayItemPresentation> presentation_;
  std::function<void(const std::string&)> on_select_;
  std::function<bool()> is_blocked_;
};

}  // namespace keelune::win

#endif  // RUNNER_TRAY_ICON_H_
