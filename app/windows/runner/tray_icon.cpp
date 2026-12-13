#include "tray_icon.h"

#include <shellapi.h>

#include <algorithm>
#include <cstring>
#include <utility>

#include "resource.h"
#include "utils.h"

namespace keelune::win {

namespace {

constexpr UINT kTrayIconId = 1;
constexpr UINT kMenuCommandBase = 1000;
constexpr size_t kMaxTrayTooltipChars = 127;

}  // namespace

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

std::wstring EscapeMenuAmpersands(std::wstring_view text) {
  std::wstring out;
  out.reserve(text.size());
  for (const wchar_t ch : text) {
    out.push_back(ch);
    if (ch == L'&') {
      out.push_back(L'&');
    }
  }
  return out;
}

std::wstring FormatTrayTooltip(std::wstring_view header) {
  if (header.empty()) {
    return L"Keelune";
  }
  const size_t count = std::min(header.size(), kMaxTrayTooltipChars);
  return std::wstring(header.substr(0, count));
}

TrayIconController::~TrayIconController() {
  Remove();
  ReleaseIcon();
}

void TrayIconController::Attach(
    HWND hwnd,
    UINT callback_msg,
    std::function<void(const std::string&)> on_select,
    std::function<bool()> is_blocked) {
  hwnd_ = hwnd;
  callback_msg_ = callback_msg;
  on_select_ = std::move(on_select);
  is_blocked_ = std::move(is_blocked);
  taskbar_created_msg_ = ::RegisterWindowMessageW(L"TaskbarCreated");
  RefreshIcon();
}

void TrayIconController::ReleaseIcon() {
  if (owns_icon_ && icon_handle_ != nullptr) {
    ::DestroyIcon(icon_handle_);
  }
  icon_handle_ = nullptr;
  owns_icon_ = false;
}

void TrayIconController::RefreshIcon() {
  const UINT window_dpi = hwnd_ != nullptr ? ::GetDpiForWindow(hwnd_) : 0;
  const UINT dpi = window_dpi != 0 ? window_dpi : 96;
  HICON next = static_cast<HICON>(::LoadImageW(
      ::GetModuleHandleW(nullptr), MAKEINTRESOURCEW(IDI_TRAY_ICON), IMAGE_ICON,
      ::GetSystemMetricsForDpi(SM_CXSMICON, dpi),
      ::GetSystemMetricsForDpi(SM_CYSMICON, dpi), 0));
  const bool owned = next != nullptr;
  if (!owned) {
    next = ::LoadIconW(nullptr, IDI_APPLICATION);
  }
  HICON previous = icon_handle_;
  const bool previous_owned = owns_icon_;
  icon_handle_ = next;
  owns_icon_ = owned;
  if (installed_) {
    ApplyToShell();
  }
  if (previous_owned && previous != nullptr) {
    ::DestroyIcon(previous);
  }
}

bool TrayIconController::SetPresentation(std::optional<TrayItemPresentation> presentation) {
  if (!presentation.has_value()) {
    Remove();
    return true;
  }
  if (hwnd_ == nullptr || !presentation->IsValid()) {
    return false;
  }
  std::optional<TrayItemPresentation> previous = std::move(presentation_);
  presentation_ = std::move(presentation);
  if (!ApplyToShell()) {
    presentation_ = std::move(previous);
    return false;
  }
  return true;
}

bool TrayIconController::ApplyToShell() {
  if (hwnd_ == nullptr || !presentation_.has_value()) {
    return false;
  }
  auto header_w = Utf16FromUtf8(presentation_->header);
  if (!header_w.has_value()) {
    return false;
  }
  const std::wstring tip = FormatTrayTooltip(*header_w);

  NOTIFYICONDATAW nid{};
  nid.cbSize = sizeof(nid);
  nid.hWnd = hwnd_;
  nid.uID = kTrayIconId;
  nid.uFlags = NIF_MESSAGE | NIF_ICON | NIF_TIP;
  nid.uCallbackMessage = callback_msg_;
  nid.hIcon = icon_handle_;
  const size_t copy_len = std::min(tip.size(), sizeof(nid.szTip) / sizeof(wchar_t) - 1);
  if (copy_len > 0) {
    std::wmemcpy(nid.szTip, tip.data(), copy_len);
  }
  nid.szTip[copy_len] = L'\0';

  BOOL ok = FALSE;
  if (installed_) {
    ok = ::Shell_NotifyIconW(NIM_MODIFY, &nid);
    if (!ok) {
      ok = ::Shell_NotifyIconW(NIM_ADD, &nid);
    }
  } else {
    ok = ::Shell_NotifyIconW(NIM_ADD, &nid);
  }
  installed_ = (ok != FALSE);
  return installed_;
}

void TrayIconController::Remove() {
  if (installed_ && hwnd_ != nullptr) {
    NOTIFYICONDATAW nid{};
    nid.cbSize = sizeof(nid);
    nid.hWnd = hwnd_;
    nid.uID = kTrayIconId;
    ::Shell_NotifyIconW(NIM_DELETE, &nid);
  }
  installed_ = false;
  presentation_.reset();
}

void TrayIconController::OnDpiChanged() {
  RefreshIcon();
}

void TrayIconController::OnTaskbarCreated() {
  if (presentation_.has_value() && hwnd_ != nullptr) {
    installed_ = false;
    ApplyToShell();
  }
}

HMENU CreateTrayPopupMenu(const TrayItemPresentation& snapshot) {
  HMENU menu = ::CreatePopupMenu();
  if (menu == nullptr) {
    return nullptr;
  }
  bool has_item = false;
  bool last_separator = false;
  if (!snapshot.header.empty()) {
    auto header_w = Utf16FromUtf8(snapshot.header);
    if (header_w.has_value()) {
      const std::wstring escaped_header = EscapeMenuAmpersands(*header_w);
      ::AppendMenuW(menu, MF_STRING | MF_DISABLED | MF_GRAYED, 0, escaped_header.c_str());
      has_item = true;
      if (!snapshot.actions.empty()) {
        ::AppendMenuW(menu, MF_SEPARATOR, 0, nullptr);
        last_separator = true;
      }
    }
  }
  for (size_t i = 0; i < snapshot.actions.size(); ++i) {
    const auto& action = snapshot.actions[i];
    if (action.separator_before && has_item && !last_separator) {
      ::AppendMenuW(menu, MF_SEPARATOR, 0, nullptr);
    }
    auto title_w = Utf16FromUtf8(action.title);
    const std::wstring escaped_title =
        title_w.has_value() ? EscapeMenuAmpersands(*title_w) : std::wstring(L"");
    const UINT flags = MF_STRING | (action.enabled ? MF_ENABLED : (MF_DISABLED | MF_GRAYED));
    ::AppendMenuW(menu, flags, kMenuCommandBase + static_cast<UINT>(i), escaped_title.c_str());
    has_item = true;
    last_separator = false;
  }
  return menu;
}

bool DispatchTrayPrimary(
    const TrayItemPresentation& presentation,
    UINT message,
    bool blocked,
    const std::function<void(const std::string&)>& on_select) {
  if (message != WM_LBUTTONUP && message != WM_LBUTTONDBLCLK) {
    return false;
  }
  if (!blocked && !presentation.primary_reference.empty() && on_select) {
    on_select(presentation.primary_reference);
  }
  return true;
}

void TrayIconController::HandleTrayMessage(LPARAM lparam) {
  const UINT msg = static_cast<UINT>(LOWORD(lparam));
  if (msg != WM_RBUTTONUP && msg != WM_LBUTTONUP && msg != WM_LBUTTONDBLCLK &&
      msg != WM_CONTEXTMENU) {
    return;
  }
  if (menu_open_ || hwnd_ == nullptr || !presentation_.has_value() ||
      (is_blocked_ && is_blocked_())) {
    return;
  }
  const TrayItemPresentation snapshot = *presentation_;
  if (DispatchTrayPrimary(snapshot, msg, false, on_select_)) {
    return;
  }
  HMENU menu = CreateTrayPopupMenu(snapshot);
  if (menu == nullptr) {
    return;
  }
  POINT pt{};
  ::GetCursorPos(&pt);
  ::SetForegroundWindow(hwnd_);
  menu_open_ = true;
  const UINT chosen = ::TrackPopupMenuEx(
      menu, TPM_RETURNCMD | TPM_NONOTIFY | TPM_RIGHTBUTTON | TPM_LEFTALIGN | TPM_BOTTOMALIGN,
      pt.x, pt.y, hwnd_, nullptr);
  menu_open_ = false;
  ::PostMessageW(hwnd_, WM_NULL, 0, 0);
  ::DestroyMenu(menu);
  if (chosen >= kMenuCommandBase && presentation_.has_value() &&
      !(is_blocked_ && is_blocked_())) {
    const size_t idx = static_cast<size_t>(chosen - kMenuCommandBase);
    if (auto ref = snapshot.EnabledReferenceForIndex(idx)) {
      if (on_select_) {
        on_select_(*ref);
      }
    }
  }
}

}  // namespace keelune::win
