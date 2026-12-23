#ifndef RUNNER_RUST_HOST_H_
#define RUNNER_RUST_HOST_H_

#include <windows.h>

#include <atomic>
#include <condition_variable>
#include <cstdint>
#include <functional>
#include <memory>
#include <mutex>
#include <optional>
#include <queue>
#include <string>
#include <string_view>
#include <vector>

#include "../../../crates/keeva_facade/include/keeva_host.h"
#include "file_store.h"
#include "secure_store.h"
#include "tray_icon.h"
#include "web_auth.h"
#include "window_manager.h"

class FlutterWindow;

namespace keeva::win {

class PlatformChannel;

inline constexpr UINT kWmRetireWindows = WM_APP + 103;
inline constexpr UINT kWmManagerWork = WM_APP + 104;
inline constexpr UINT kWmTrayIcon = WM_APP + 105;
inline constexpr UINT kWmHostWork = WM_APP + 106;
inline constexpr UINT kWmHostQuit = WM_APP + 107;
inline constexpr UINT_PTR kWebAuthTimeoutTimerId = 1002;

uint32_t MapErrorCodeToOpStatus(std::string_view code);
std::string JsonEscape(std::string_view text);
std::string JsonEncodeStringArray(const std::vector<std::string>& items);
std::optional<std::vector<std::string>> JsonParseStringArray(std::string_view json);
std::optional<TrayItemPresentation> JsonParseStatusItem(std::string_view json);
std::string EncodeFileSelectionJson(const FileReferenceInfo& info);
std::string EncodeSaveGrantJson(const SaveGrantInfo& info);
std::string EncodeFileIdentityJson(const FileIdentity& identity);
std::string EncodeCreatedFileJson(const CreatedFileInfo& info);
std::vector<uint8_t> EncodeReadFilePayload(const FileReadInfo& info);
std::string DetectOsLocale();

class RustHost {
 public:
  RustHost() = default;
  ~RustHost();

  RustHost(const RustHost&) = delete;
  RustHost& operator=(const RustHost&) = delete;

  bool Load();
  void Unload();
  bool is_loaded() const { return loaded_; }

  bool Init(const KeevaPlatformVTable& vtable, const std::string& support_dir,
            const std::string& locale);
  void Shutdown();
  void SetLocale(const std::string& locale);
  void ReportSystemEvent(uint32_t event_code);
  void ExecuteStatusAction(const std::string& reference);
  void FileDropped(const std::string& handle);
  void SetUiAttached(const std::string& window_id, bool attached);
  void BeginCloseCoordination(uint32_t kind, const std::string& secondary_ids_json);
  void ReportWindowCloseResult(const std::string& request_id, bool approved);
  void WakeNow();
  void CompleteOp(uint64_t op_id, uint32_t status, const uint8_t* payload, size_t payload_len,
                  const char* sys_domain, int32_t sys_code);

 private:
  using InitFn = bool (*)(const KeevaPlatformVTable*, const char*, const char*);
  using ShutdownFn = void (*)();
  using SetLocaleFn = void (*)(const char*);
  using ReportSystemEventFn = void (*)(uint32_t);
  using ExecuteStatusActionFn = void (*)(const char*);
  using FileDroppedFn = void (*)(const char*);
  using SetUiAttachedFn = void (*)(const char*, bool);
  using BeginCloseCoordinationFn = void (*)(uint32_t, const char*);
  using ReportWindowCloseResultFn = void (*)(const char*, bool);
  using WakeNowFn = void (*)();
  using CompleteOpFn = void (*)(uint64_t, uint32_t, const uint8_t*, size_t, const char*, int32_t);

  HMODULE module_ = nullptr;
  bool loaded_ = false;
  InitFn init_fn_ = nullptr;
  ShutdownFn shutdown_fn_ = nullptr;
  SetLocaleFn set_locale_fn_ = nullptr;
  ReportSystemEventFn report_system_event_fn_ = nullptr;
  ExecuteStatusActionFn execute_status_action_fn_ = nullptr;
  FileDroppedFn file_dropped_fn_ = nullptr;
  SetUiAttachedFn set_ui_attached_fn_ = nullptr;
  BeginCloseCoordinationFn begin_close_coordination_fn_ = nullptr;
  ReportWindowCloseResultFn report_window_close_result_fn_ = nullptr;
  WakeNowFn wake_now_fn_ = nullptr;
  CompleteOpFn complete_op_fn_ = nullptr;
};

class AppHost {
 public:
  explicit AppHost(std::wstring data_dir);
  ~AppHost();

  AppHost(const AppHost&) = delete;
  AppHost& operator=(const AppHost&) = delete;

  bool Start();
  void Shutdown();
  void SetMainDartArguments(std::vector<std::string> dart_args);
  bool ActivateMainWindow();

  HWND host_hwnd() const { return host_hwnd_; }
  const std::wstring& data_dir() const { return data_dir_; }
  WindowManager* window_manager() { return &window_manager_; }
  DroppedFileHandles* drops() const { return drops_.get(); }
  SaveGrantStore* grants() const { return grants_.get(); }
  WindowsSecureStore* secure_store() const { return secure_store_.get(); }

  void SetMainWindow(FlutterWindow* main_window);
  void OnMainWindowDestroyed(FlutterWindow* main_window);
  void OnDpiChanged();

  void ReportSystemEvent(uint32_t event_code);
  void SetUiAttached(const std::string& window_id, bool attached);
  void HandleFileDrop(std::wstring path, PlatformChannel* active_channel);
  void BeginCloseCoordination(uint32_t kind);
  void HandleQueryEndSession();
  void ReportWindowCloseResult(const std::string& request_id, bool approved);

  bool has_modal_dialog() const { return modal_dialog_depth_.load() > 0; }
  bool IsUiBlockedForTray() const {
    return modal_dialog_depth_.load() > 0 || termination_draining_;
  }

  void PostToHostThread(std::function<void()> task);
  void RunWorker(std::function<void()> task);
  void CompleteOpResult(uint64_t op_id, uint32_t status, const std::vector<uint8_t>& payload,
                        const std::optional<SystemError>& system_error);
  void CompleteOpError(uint64_t op_id, const FileOpError& error);
  void CompleteOpOkEmpty(uint64_t op_id);
  void CompleteOpOkBytes(uint64_t op_id, const uint8_t* data, size_t len);
  void CompleteOpOkString(uint64_t op_id, std::string_view text);

 private:
  bool CreateHostWindow();
  void DestroyHostWindow();
  void DrainHostWork();
  void HideMainWindow();
  HWND DialogOwnerHwnd() const;
  HWND AuthOwnerHwnd() const;
  void BeginModalDialog();
  void EndModalDialog();
  void FinishProcessExit();
  void CompleteShutdownAndQuit();
  KeevaPlatformVTable BuildVTable();

  static LRESULT CALLBACK HostWndProc(HWND hwnd, UINT message, WPARAM wparam,
                                      LPARAM lparam) noexcept;
  LRESULT HandleHostMessage(HWND hwnd, UINT message, WPARAM wparam, LPARAM lparam) noexcept;

  static void CbPickOpenFile(void* user_data, uint64_t op_id, const char* extensions_json);
  static void CbPickSaveFile(void* user_data, uint64_t op_id, const char* suggested_name,
                             const char* extensions_json);
  static void CbApplicationSupportDirectory(void* user_data, uint64_t op_id);
  static void CbCreateReference(void* user_data, uint64_t op_id, const char* handle);
  static void CbReadFile(void* user_data, uint64_t op_id, const char* reference,
                         uint64_t max_bytes);
  static void CbAtomicReplace(void* user_data, uint64_t op_id, const char* reference,
                              const uint8_t* bytes, size_t len);
  static void CbWriteNewFile(void* user_data, uint64_t op_id, const char* grant,
                             const uint8_t* bytes, size_t len);
  static void CbKeychainPut(void* user_data, uint64_t op_id, const char* account,
                            const uint8_t* bytes, size_t len, uint32_t policy,
                            const char* prompt);
  static void CbKeychainGet(void* user_data, uint64_t op_id, const char* account,
                            bool interactive, const char* prompt);
  static void CbKeychainDelete(void* user_data, uint64_t op_id, const char* account);
  static void CbKeychainList(void* user_data, uint64_t op_id);
  static void CbBiometricCapability(void* user_data, uint64_t op_id);
  static void CbClipboardWrite(void* user_data, uint64_t op_id, const char* text,
                               bool concealed);
  static void CbClipboardClearIfToken(void* user_data, uint64_t op_id,
                                      const char* clipboard_token);
  static void CbClipboardReadImage(void* user_data, uint64_t op_id, uint32_t max_edge_px,
                                   uint64_t max_bytes);
  static void CbCaptureScreenImage(void* user_data, uint64_t op_id, bool has_display_id,
                                   uint32_t display_id, bool exclude_self, uint32_t max_edge_px,
                                   uint64_t max_bytes);
  static void CbPickPhotoImage(void* user_data, uint64_t op_id, uint32_t max_edge_px,
                               uint64_t max_bytes);
  static void CbCaptureCameraImage(void* user_data, uint64_t op_id, uint32_t max_edge_px,
                                   uint64_t max_bytes);
  static void CbOpenUrl(void* user_data, uint64_t op_id, const char* url);
  static void CbOpenWebAuth(void* user_data, uint64_t op_id, const char* auth_url,
                            const char* callback_scheme);

  static void CbReleaseReference(void* user_data, const char* reference);
  static void CbDiscardHandle(void* user_data, const char* handle);
  static void CbDiscardSaveGrant(void* user_data, const char* grant);
  static void CbRevealInFileManager(void* user_data, const char* reference);
  static void CbSetStatusItem(void* user_data, const char* status_item_json);
  static void CbActivateWindow(void* user_data);
  static void CbHideWindow(void* user_data);
  static void CbOpenSettingsWindow(void* user_data, const char* argument);
  static void CbCloseSecondaryWindows(void* user_data);
  static void CbRequestApplicationTermination(void* user_data);

  static void CbPromptWindowClose(void* user_data, const char* request_id, const char* window_id,
                                  uint32_t scope);
  static void CbHideSecondaryWindow(void* user_data, const char* window_id);
  static void CbRestoreSecondaryWindows(void* user_data, const char* window_ids_json);
  static void CbCompleteTermination(void* user_data, const char* close_window_ids_json);

  std::wstring data_dir_;
  HWND host_hwnd_ = nullptr;
  bool class_registered_ = false;
  bool wts_registered_ = false;
  bool rust_initialized_ = false;
  bool shutdown_done_ = false;
  bool termination_draining_ = false;
  bool pending_quit_after_modal_ = false;

  RustHost rust_;
  std::shared_ptr<DroppedFileHandles> drops_;
  std::shared_ptr<SaveGrantStore> grants_;
  std::shared_ptr<WindowsSecureStore> secure_store_;
  TrayIconController tray_icon_;
  WebAuthController web_auth_;
  WindowManager window_manager_;
  enum class MainEngineState { kHeadless, kRunning, kDraining };

  MainEngineState main_engine_state_ = MainEngineState::kHeadless;
  uint64_t main_engine_generation_ = 0;
  bool pending_main_activate_ = false;
  std::vector<std::string> main_dart_args_;
  std::unique_ptr<FlutterWindow> owned_main_window_;
  FlutterWindow* main_window_ = nullptr;
  std::atomic<HWND> main_hwnd_{nullptr};

  std::mutex work_mutex_;
  std::condition_variable workers_cv_;
  bool alive_ = true;
  int active_workers_ = 0;
  std::queue<std::function<void()>> work_queue_;
  std::atomic<int> modal_dialog_depth_{0};
};

}  // namespace keeva::win

#endif  // RUNNER_RUST_HOST_H_
