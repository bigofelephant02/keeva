#ifndef RUNNER_RUST_HOST_H_
#define RUNNER_RUST_HOST_H_

#include <cstddef>
#include <cstdint>
#include <condition_variable>
#include <functional>
#include <memory>
#include <mutex>
#include <optional>
#include <string>
#include <string_view>
#include <thread>
#include <vector>

#include "../../../crates/keeva_facade/include/keeva_host.h"

namespace keeva::linux_host {

class DroppedFileHandles;
struct FileOpError;
class LinuxClipboardStore;
class LinuxSecureStore;
class PlatformWindowHost;
class SaveGrantStore;
class TrayIconController;
class WebAuthController;
class WindowManager;

struct RustHostServices {
  PlatformWindowHost* window_host = nullptr;
  WindowManager* window_manager = nullptr;
  TrayIconController* tray = nullptr;
  WebAuthController* web_auth = nullptr;
  LinuxClipboardStore* clipboard = nullptr;
  std::shared_ptr<LinuxSecureStore> secure_store;
  std::shared_ptr<DroppedFileHandles> drops;
  std::shared_ptr<SaveGrantStore> grants;
};

struct HostCallbackState {
  std::mutex mutex;
  std::condition_variable cv;
  bool alive = true;
  int active_workers = 0;
};

class RustHost {
 public:
  RustHost();
  ~RustHost();

  RustHost(const RustHost&) = delete;
  RustHost& operator=(const RustHost&) = delete;

  bool LoadAndInit(
      const RustHostServices& services,
      const std::string& support_dir,
      const std::string& locale);
  void Shutdown();

  bool IsLoaded() const { return loaded_; }
  bool IsUiBlockedForModal() const { return modal_dialog_depth_ > 0; }

  void SetLocale(const std::string& locale);
  void ReportSystemEvent(std::string_view event_name);
  void ReportSystemEventCode(uint32_t event_code);
  void ExecuteStatusAction(const std::string& reference);
  void FileDropped(const std::string& handle);
  void SetUiAttached(const std::string& window_id, bool attached);
  void BeginCloseCoordination(uint32_t kind, const std::vector<std::string>& secondary_ids);
  void ReportWindowCloseResult(const std::string& request_id, bool approved);
  void WakeNow();
  void CompleteOp(
      uint64_t op_id,
      uint32_t status,
      const uint8_t* payload,
      size_t payload_len,
      const char* sys_domain,
      int32_t sys_code);

 private:
  struct Symbols {
    decltype(&::keeva_host_init) init = nullptr;
    decltype(&::keeva_host_shutdown) shutdown = nullptr;
    decltype(&::keeva_host_set_locale) set_locale = nullptr;
    decltype(&::keeva_host_report_system_event) report_system_event = nullptr;
    decltype(&::keeva_host_execute_status_action) execute_status_action = nullptr;
    decltype(&::keeva_host_file_dropped) file_dropped = nullptr;
    decltype(&::keeva_host_set_ui_attached) set_ui_attached = nullptr;
    decltype(&::keeva_host_begin_close_coordination) begin_close_coordination = nullptr;
    decltype(&::keeva_host_report_window_close_result) report_window_close_result = nullptr;
    decltype(&::keeva_host_wake_now) wake_now = nullptr;
    decltype(&::keeva_host_complete_op) complete_op = nullptr;
  };

  bool LoadLibrary();
  KeevaPlatformVTable BuildVTable();
  bool IsMainThread() const;
  void PostToMain(std::function<void()> fn);
  bool PostToMainAndWait(std::function<void()> fn);
  void RunAsync(std::function<void()> task);
  void CompleteEmpty(uint64_t op_id, uint32_t status, const char* sys_domain = nullptr, int32_t sys_code = 0);
  void CompleteUtf8(uint64_t op_id, uint32_t status, const std::string& text);
  void CompleteError(uint64_t op_id, const FileOpError& error);

  static void CbPickOpenFile(void* user_data, uint64_t op_id, const char* extensions_json);
  static void CbPickSaveFile(
      void* user_data, uint64_t op_id, const char* suggested_name, const char* extensions_json);
  static void CbApplicationSupportDirectory(void* user_data, uint64_t op_id);
  static void CbCreateReference(void* user_data, uint64_t op_id, const char* handle);
  static void CbReadFile(void* user_data, uint64_t op_id, const char* reference, uint64_t max_bytes);
  static void CbAtomicReplace(
      void* user_data, uint64_t op_id, const char* reference, const uint8_t* bytes, size_t len);
  static void CbWriteNewFile(
      void* user_data, uint64_t op_id, const char* grant, const uint8_t* bytes, size_t len);

  static void CbKeychainPut(
      void* user_data,
      uint64_t op_id,
      const char* account,
      const uint8_t* bytes,
      size_t len,
      uint32_t policy,
      const char* prompt);
  static void CbKeychainGet(
      void* user_data, uint64_t op_id, const char* account, bool interactive, const char* prompt);
  static void CbKeychainDelete(void* user_data, uint64_t op_id, const char* account);
  static void CbKeychainList(void* user_data, uint64_t op_id);
  static void CbBiometricCapability(void* user_data, uint64_t op_id);

  static void CbClipboardWrite(void* user_data, uint64_t op_id, const char* text, bool concealed);
  static void CbClipboardClearIfToken(
      void* user_data, uint64_t op_id, const char* clipboard_token);
  static void CbClipboardReadImage(
      void* user_data, uint64_t op_id, uint32_t max_edge_px, uint64_t max_bytes);
  static void CbCaptureScreenImage(
      void* user_data,
      uint64_t op_id,
      bool has_display_id,
      uint32_t display_id,
      bool exclude_self,
      uint32_t max_edge_px,
      uint64_t max_bytes);
  static void CbPickPhotoImage(
      void* user_data, uint64_t op_id, uint32_t max_edge_px, uint64_t max_bytes);
  static void CbCaptureCameraImage(
      void* user_data, uint64_t op_id, uint32_t max_edge_px, uint64_t max_bytes);

  static void CbOpenUrl(void* user_data, uint64_t op_id, const char* url);
  static void CbOpenWebAuth(
      void* user_data, uint64_t op_id, const char* auth_url, const char* callback_scheme);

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

  static void CbPromptWindowClose(
      void* user_data, const char* request_id, const char* window_id, uint32_t scope);
  static void CbHideSecondaryWindow(void* user_data, const char* window_id);
  static void CbRestoreSecondaryWindows(void* user_data, const char* window_ids_json);
  static void CbCompleteTermination(void* user_data, const char* close_window_ids_json);

  void* dl_handle_ = nullptr;
  Symbols symbols_;
  RustHostServices services_;
  KeevaPlatformVTable vtable_{};
  std::shared_ptr<HostCallbackState> state_;
  std::thread::id main_thread_id_;
  bool loaded_ = false;
  bool initialized_ = false;
  bool shutting_down_ = false;
  int modal_dialog_depth_ = 0;
};

}  // namespace keeva::linux_host

#endif  // RUNNER_RUST_HOST_H_
