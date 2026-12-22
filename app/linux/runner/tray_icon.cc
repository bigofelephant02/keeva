#include "tray_icon.h"

#include <dlfcn.h>
#include <gtk/gtk.h>

#include <algorithm>
#include <utility>

namespace keeva::linux_host {

namespace {

constexpr int kAppIndicatorCategoryApplicationStatus = 0;
constexpr int kAppIndicatorStatusPassive = 0;
constexpr int kAppIndicatorStatusActive = 1;
constexpr size_t kMaxTrayLabelBytes = 128;

using AppIndicatorNewFn = void* (*)(const gchar*, const gchar*, int);
using AppIndicatorSetStatusFn = void (*)(void*, int);
using AppIndicatorSetMenuFn = void (*)(void*, GtkMenu*);
using AppIndicatorSetTitleFn = void (*)(void*, const gchar*);
using AppIndicatorSetIconFullFn = void (*)(void*, const gchar*, const gchar*);
using AppIndicatorSetSecondaryActivateTargetFn = void (*)(void*, GtkWidget*);

void* TryOpenAppIndicator() {
  void* handle = ::dlopen("libayatana-appindicator3.so.1", RTLD_LAZY | RTLD_LOCAL);
  if (handle == nullptr) {
    handle = ::dlopen("libappindicator3.so.1", RTLD_LAZY | RTLD_LOCAL);
  }
  return handle;
}

template <typename Fn>
bool LoadSym(void* handle, const char* name, Fn* out) {
  void* sym = ::dlsym(handle, name);
  if (sym == nullptr) {
    return false;
  }
  *out = reinterpret_cast<Fn>(sym);
  return true;
}

}  // namespace

struct TrayIconController::IndicatorApi {
  AppIndicatorNewFn create = nullptr;
  AppIndicatorSetStatusFn set_status = nullptr;
  AppIndicatorSetMenuFn set_menu = nullptr;
  AppIndicatorSetTitleFn set_title = nullptr;
  AppIndicatorSetIconFullFn set_icon_full = nullptr;
  AppIndicatorSetSecondaryActivateTargetFn set_secondary_target = nullptr;
};

bool TrayItemPresentation::IsValid() const {
  for (const auto& action : actions) {
    if (action.enabled && action.reference.empty()) {
      return false;
    }
  }
  return true;
}

std::optional<std::string> TrayItemPresentation::EnabledReferenceForIndex(size_t index) const {
  if (index >= actions.size()) {
    return std::nullopt;
  }
  const auto& action = actions[index];
  if (!action.enabled || action.reference.empty()) {
    return std::nullopt;
  }
  return action.reference;
}

std::string EscapeGtkMenuMnemonic(std::string_view text) {
  std::string out;
  out.reserve(text.size());
  for (char ch : text) {
    out.push_back(ch);
    if (ch == '_') {
      out.push_back('_');
    }
  }
  return out;
}

std::string FormatTrayLabel(std::string_view header) {
  if (header.empty()) {
    return "Keeva";
  }
  const size_t count = std::min(header.size(), kMaxTrayLabelBytes);
  return std::string(header.substr(0, count));
}

bool TrayIconController::IsAppIndicatorAvailable() {
  void* handle = TryOpenAppIndicator();
  if (handle == nullptr) {
    return false;
  }
  IndicatorApi probe;
  const bool ok =
      LoadSym(handle, "app_indicator_new", &probe.create) &&
      LoadSym(handle, "app_indicator_set_status", &probe.set_status) &&
      LoadSym(handle, "app_indicator_set_menu", &probe.set_menu) &&
      LoadSym(handle, "app_indicator_set_title", &probe.set_title) &&
      LoadSym(handle, "app_indicator_set_icon_full", &probe.set_icon_full) &&
      LoadSym(handle, "app_indicator_set_secondary_activate_target", &probe.set_secondary_target);
  ::dlclose(handle);
  return ok;
}

TrayIconController::~TrayIconController() {
  Remove();
  Unload();
}

void TrayIconController::Attach(
    std::function<void(const std::string&)> on_select,
    std::function<bool()> is_blocked,
    std::string icon_name) {
  on_select_ = std::move(on_select);
  is_blocked_ = std::move(is_blocked);
  if (!icon_name.empty()) {
    icon_name_ = std::move(icon_name);
  }
}

bool TrayIconController::EnsureLoaded() {
  if (api_ != nullptr) {
    return true;
  }
  dl_handle_ = TryOpenAppIndicator();
  if (dl_handle_ == nullptr) {
    return false;
  }
  auto* api = new IndicatorApi();
  const bool ok =
      LoadSym(dl_handle_, "app_indicator_new", &api->create) &&
      LoadSym(dl_handle_, "app_indicator_set_status", &api->set_status) &&
      LoadSym(dl_handle_, "app_indicator_set_menu", &api->set_menu) &&
      LoadSym(dl_handle_, "app_indicator_set_title", &api->set_title) &&
      LoadSym(dl_handle_, "app_indicator_set_icon_full", &api->set_icon_full) &&
      LoadSym(dl_handle_, "app_indicator_set_secondary_activate_target", &api->set_secondary_target);
  if (!ok) {
    delete api;
    ::dlclose(dl_handle_);
    dl_handle_ = nullptr;
    return false;
  }
  api_ = api;
  return true;
}

void TrayIconController::Unload() {
  ClearMenu();
  if (indicator_ != nullptr) {
    g_object_unref(indicator_);
    indicator_ = nullptr;
  }
  delete api_;
  api_ = nullptr;
  if (dl_handle_ != nullptr) {
    ::dlclose(dl_handle_);
    dl_handle_ = nullptr;
  }
}

void TrayIconController::ClearMenu() {
  if (indicator_ != nullptr && api_ != nullptr) {
    api_->set_secondary_target(indicator_, nullptr);
  }
  if (menu_ != nullptr) {
    gtk_widget_destroy(menu_);
    menu_ = nullptr;
  }
  for (auto* binding : bindings_) {
    delete binding;
  }
  bindings_.clear();
}

void TrayIconController::OnMenuItemActivated(GtkWidget*, void* user_data) {
  auto* binding = static_cast<MenuActionBinding*>(user_data);
  if (binding == nullptr || binding->owner == nullptr) {
    return;
  }
  if (binding->owner->is_blocked_ && binding->owner->is_blocked_()) {
    return;
  }
  if (binding->owner->on_select_ && !binding->reference.empty()) {
    binding->owner->on_select_(binding->reference);
  }
}

void TrayIconController::RebuildMenu() {
  if (indicator_ == nullptr || api_ == nullptr || !presentation_.has_value()) {
    return;
  }
  ClearMenu();
  menu_ = gtk_menu_new();

  const std::string label = EscapeGtkMenuMnemonic(FormatTrayLabel(presentation_->header));
  GtkWidget* header_item = gtk_menu_item_new_with_mnemonic(label.c_str());
  gtk_widget_set_sensitive(header_item, FALSE);
  gtk_menu_shell_append(GTK_MENU_SHELL(menu_), header_item);
  gtk_menu_shell_append(GTK_MENU_SHELL(menu_), gtk_separator_menu_item_new());

  GtkWidget* primary_widget = nullptr;
  for (const auto& action : presentation_->actions) {
    if (action.separator_before) {
      gtk_menu_shell_append(GTK_MENU_SHELL(menu_), gtk_separator_menu_item_new());
    }
    const std::string item_label = EscapeGtkMenuMnemonic(action.title);
    GtkWidget* item = gtk_menu_item_new_with_mnemonic(item_label.c_str());
    gtk_widget_set_sensitive(item, action.enabled ? TRUE : FALSE);
    if (action.enabled && !action.reference.empty()) {
      auto* binding = new MenuActionBinding{this, action.reference};
      bindings_.push_back(binding);
      g_signal_connect(item, "activate", G_CALLBACK(OnMenuItemActivated), binding);
      if (primary_widget == nullptr && action.reference == presentation_->primary_reference) {
        primary_widget = item;
      }
    }
    gtk_menu_shell_append(GTK_MENU_SHELL(menu_), item);
  }

  gtk_widget_show_all(menu_);
  api_->set_menu(indicator_, GTK_MENU(menu_));
  api_->set_title(indicator_, FormatTrayLabel(presentation_->header).c_str());
  api_->set_icon_full(indicator_, icon_name_.c_str(), "Keeva");
  if (primary_widget != nullptr) {
    api_->set_secondary_target(indicator_, primary_widget);
  }
}

bool TrayIconController::SetPresentation(std::optional<TrayItemPresentation> presentation) {
  if (!presentation.has_value()) {
    Remove();
    return true;
  }
  if (!presentation->IsValid()) {
    return false;
  }
  presentation_ = std::move(presentation);
  if (!EnsureLoaded()) {
    // Environments without AppIndicator degrade gracefully without failing startup.
    return true;
  }
  if (indicator_ == nullptr) {
    indicator_ = api_->create(
        "tech.taicheng.keeva",
        icon_name_.c_str(),
        kAppIndicatorCategoryApplicationStatus);
    if (indicator_ == nullptr) {
      return true;
    }
  }
  RebuildMenu();
  api_->set_status(indicator_, kAppIndicatorStatusActive);
  return true;
}

void TrayIconController::Remove() {
  presentation_.reset();
  if (indicator_ != nullptr && api_ != nullptr) {
    api_->set_status(indicator_, kAppIndicatorStatusPassive);
  }
  ClearMenu();
}

}  // namespace keeva::linux_host
