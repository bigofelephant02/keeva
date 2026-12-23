#ifndef KEEVA_HOST_H
#define KEEVA_HOST_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

#define KEEVA_HOST_ABI_VERSION 1u

/* Completion status codes passed to keeva_host_complete_op. */
#define KEEVA_OP_OK 0
#define KEEVA_OP_ERR_NOT_FOUND 1
#define KEEVA_OP_ERR_PERMISSION_DENIED 2
#define KEEVA_OP_ERR_ALREADY_EXISTS 3
#define KEEVA_OP_ERR_TOO_LARGE 4
#define KEEVA_OP_ERR_INVALID_REFERENCE 5
#define KEEVA_OP_ERR_UNSUPPORTED 6
#define KEEVA_OP_ERR_IO 7
#define KEEVA_OP_ERR_OUTCOME_UNCERTAIN 8
#define KEEVA_OP_ERR_UNEXPECTED 9
#define KEEVA_OP_ERR_CANCELLED 10
#define KEEVA_OP_ERR_UNAVAILABLE 11
#define KEEVA_OP_ERR_FAILED 12
#define KEEVA_OP_ERR_EMPTY 13

/* System event codes passed to keeva_host_report_system_event. */
#define KEEVA_SYS_EVENT_SCREEN_LOCKED 0
#define KEEVA_SYS_EVENT_WILL_SLEEP 1
#define KEEVA_SYS_EVENT_DID_WAKE 2
#define KEEVA_SYS_EVENT_APP_ACTIVATED 3
#define KEEVA_SYS_EVENT_APP_DEACTIVATED 4

/* Close coordination kind passed to keeva_host_begin_close_coordination. */
#define KEEVA_CLOSE_KIND_WINDOW 0
#define KEEVA_CLOSE_KIND_TERMINATION 1

/* Close scope values delivered to prompt_window_close. */
#define KEEVA_CLOSE_SCOPE_WINDOW 0
#define KEEVA_CLOSE_SCOPE_PROCESS 1
#define KEEVA_CLOSE_SCOPE_SECONDARY_WINDOW 2

/* Keychain policy codes delivered to keychain_put. */
#define KEEVA_KEYCHAIN_POLICY_BIOMETRY_CURRENT_SET 0
#define KEEVA_KEYCHAIN_POLICY_WHEN_UNLOCKED_THIS_DEVICE_ONLY 1
#define KEEVA_KEYCHAIN_POLICY_WINDOWS_HELLO 2

/*
 * Payload conventions for keeva_host_complete_op(op_id, status, data, len, sys_domain, sys_code):
 * - pick_open_file / create_reference: JSON {"reference","display_name"?,"directory"?,"writable"?} or empty for None
 * - pick_save_file: JSON {"token","display_name"?,"directory"?,"destination_identity"?} or empty for None
 * - application_support_directory: UTF-8 path string
 * - read_file: 4-byte LE metadata JSON len + JSON {"identity"?,"writable"?} + raw file bytes
 * - atomic_replace: JSON {"scope","value"} or empty for None
 * - write_new_file: JSON {"reference","display_name"?,"directory"?,"identity"?}
 * - keychain_put / keychain_delete: empty
 * - keychain_get: raw secret bytes
 * - keychain_list: JSON array of UTF-8 account strings
 * - biometric_capability: UTF-8 ("touchId"|"faceId"|"fingerprint"|"device"|"windowsHello") or empty for None
 * - clipboard_write: UTF-8 clipboard token or empty for None
 * - clipboard_clear_if_token: UTF-8 ("cleared"|"ownerChanged"|"failed")
 * - clipboard_read_image / capture_screen_image / pick_photo_image / capture_camera_image: raw PNG bytes
 * - open_url: 1 byte (0 or 1)
 * - open_web_auth: UTF-8 callback URL bytes
 *
 * sys_domain: nullable UTF-8 whitelisted domain string (e.g. "cocoa", "posix", "win32", "h_result").
 *
 * NOTE: Callback names in KeevaPlatformVTable strictly match snake_case forms of
 * crates/keeva_platform/src/lib.rs CAPABILITIES plus close-coordination callbacks.
 * LocalIPC is owned entirely in Rust (Option 2B) and never appears in this vtable.
 */
typedef struct KeevaPlatformVTable {
  uint32_t abi_version;
  void *user_data;

  /* Asynchronous request/receipt OS operations (reply via keeva_host_complete_op). */
  void (*pick_open_file)(void *user_data, uint64_t op_id, const char *extensions_json);
  void (*pick_save_file)(void *user_data, uint64_t op_id, const char *suggested_name, const char *extensions_json);
  void (*application_support_directory)(void *user_data, uint64_t op_id);
  void (*create_reference)(void *user_data, uint64_t op_id, const char *handle);
  void (*read_file)(void *user_data, uint64_t op_id, const char *reference, uint64_t max_bytes);
  void (*atomic_replace)(void *user_data, uint64_t op_id, const char *reference, const uint8_t *bytes, size_t len);
  void (*write_new_file)(void *user_data, uint64_t op_id, const char *grant, const uint8_t *bytes, size_t len);

  void (*keychain_put)(void *user_data, uint64_t op_id, const char *account, const uint8_t *bytes, size_t len, uint32_t policy, const char *prompt);
  void (*keychain_get)(void *user_data, uint64_t op_id, const char *account, bool interactive, const char *prompt);
  void (*keychain_delete)(void *user_data, uint64_t op_id, const char *account);
  void (*keychain_list)(void *user_data, uint64_t op_id);
  void (*biometric_capability)(void *user_data, uint64_t op_id);

  void (*clipboard_write)(void *user_data, uint64_t op_id, const char *text, bool concealed);
  void (*clipboard_clear_if_token)(void *user_data, uint64_t op_id, const char *clipboard_token);
  void (*clipboard_read_image)(void *user_data, uint64_t op_id, uint32_t max_edge_px, uint64_t max_bytes);
  void (*capture_screen_image)(void *user_data, uint64_t op_id, bool has_display_id, uint32_t display_id, bool exclude_self, uint32_t max_edge_px, uint64_t max_bytes);
  void (*pick_photo_image)(void *user_data, uint64_t op_id, uint32_t max_edge_px, uint64_t max_bytes);
  void (*capture_camera_image)(void *user_data, uint64_t op_id, uint32_t max_edge_px, uint64_t max_bytes);

  void (*open_url)(void *user_data, uint64_t op_id, const char *url);
  void (*open_web_auth)(void *user_data, uint64_t op_id, const char *auth_url, const char *callback_scheme);

  /* Immediate fire-and-forget OS operations. */
  void (*release_reference)(void *user_data, const char *reference);
  void (*discard_handle)(void *user_data, const char *handle);
  void (*discard_save_grant)(void *user_data, const char *grant);
  void (*reveal_in_file_manager)(void *user_data, const char *reference);
  void (*set_status_item)(void *user_data, const char *status_item_json);
  void (*activate_window)(void *user_data);
  void (*hide_window)(void *user_data);
  void (*open_settings_window)(void *user_data, const char *argument);
  void (*close_secondary_windows)(void *user_data);
  void (*request_application_termination)(void *user_data);

  /* Close / termination coordination callbacks driven by Rust CloseRuntimeDriver. */
  void (*prompt_window_close)(void *user_data, const char *request_id, const char *window_id, uint32_t scope);
  void (*hide_secondary_window)(void *user_data, const char *window_id);
  void (*restore_secondary_windows)(void *user_data, const char *window_ids_json);
  void (*complete_termination)(void *user_data, const char *close_window_ids_json);
} KeevaPlatformVTable;

/* Lifecycle and inbound host event APIs exported by keeva_facade. */
bool keeva_host_init(const KeevaPlatformVTable *vtable, const char *support_dir, const char *locale);
void keeva_host_shutdown(void);
void keeva_host_set_locale(const char *locale);
void keeva_host_report_system_event(uint32_t event_code);
void keeva_host_execute_status_action(const char *reference);
void keeva_host_file_dropped(const char *handle);
void keeva_host_set_ui_attached(const char *window_id, bool attached);
void keeva_host_begin_close_coordination(uint32_t kind, const char *secondary_ids_json);
void keeva_host_report_window_close_result(const char *request_id, bool approved);
void keeva_host_wake_now(void);
void keeva_host_complete_op(
    uint64_t op_id,
    uint32_t status,
    const uint8_t *payload,
    size_t payload_len,
    const char *sys_domain,
    int32_t sys_code);

#ifdef __cplusplus
}
#endif

#endif /* KEEVA_HOST_H */
