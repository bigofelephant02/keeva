#ifndef RUNNER_TRAY_ICON_H_
#define RUNNER_TRAY_ICON_H_

#include <cstddef>
#include <functional>
#include <optional>
#include <string>
#include <string_view>
#include <vector>

typedef struct _GtkWidget GtkWidget;

namespace keeva::linux_host {

struct TrayAction {
  std::string id;
  std::string title;
  bool enabled = false;
  std::string reference;
  bool separator_before = false;
};

struct TrayItemPresentation {
  std::string header;
  std::vector<TrayAction> actions;
  std::string primary_reference;

  bool IsValid() const;
  std::optional<std::string> EnabledReferenceForIndex(size_t index) const;
};

std::string EscapeGtkMenuMnemonic(std::string_view text);
std::string FormatTrayLabel(std::string_view header);

class TrayIconController {
 public:
  TrayIconController() = default;
  ~TrayIconController();

  TrayIconController(const TrayIconController&) = delete;
  TrayIconController& operator=(const TrayIconController&) = delete;

  void Attach(
      std::function<void(const std::string&)> on_select,
      std::function<bool()> is_blocked,
      std::string icon_name = "tech.taicheng.keeva");
  bool SetPresentation(std::optional<TrayItemPresentation> presentation);
  void Remove();

  static bool IsAppIndicatorAvailable();

 private:
  struct IndicatorApi;
  struct MenuActionBinding {
    TrayIconController* owner = nullptr;
    std::string reference;
  };

  bool EnsureLoaded();
  void Unload();
  void RebuildMenu();
  void ClearMenu();

  static void OnMenuItemActivated(GtkWidget* item, void* user_data);

  IndicatorApi* api_ = nullptr;
  void* dl_handle_ = nullptr;
  void* indicator_ = nullptr;
  GtkWidget* menu_ = nullptr;
  std::vector<MenuActionBinding*> bindings_;
  std::string icon_name_ = "tech.taicheng.keeva";
  std::optional<TrayItemPresentation> presentation_;
  std::function<void(const std::string&)> on_select_;
  std::function<bool()> is_blocked_;
};

}  // namespace keeva::linux_host

#endif  // RUNNER_TRAY_ICON_H_
