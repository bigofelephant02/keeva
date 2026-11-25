#ifndef KEEPLUNE_H
#define KEEPLUNE_H
#include <stddef.h>
#include <stdint.h>
#include <stdbool.h>

#ifdef __cplusplus
extern "C" {
#endif

/* Foundation ABI v31. Not yet a stable public SDK. Earlier entrypoints remain available.
 * Calls are synchronous: run crypto/queries on a background native queue.
 * Inputs are borrowed only for the call; caller owns/clears all input/output memory.
 * All pointers must be valid, aligned and nonoverlapping for their declared lengths.
 * NULL is accepted for zero-length inputs and query capacity=0 only.
 * No native allocations are transferred across this boundary.
 * Output structs/lengths are zeroed on failure, except BUFFER_TOO_SMALL reports size.
 * A query linearizes before a concurrent lock; an in-flight result can arrive late.
 * Consumers must compare result epoch with current session state before rendering.
 * lock_all invalidates all sessions AND pending unlock publication on this host.
 * Handles are process-local and never reused. Double close/destroy is INVALID_HANDLE.
 * Unwinding panics return INTERNAL and invalidate all hosts in this native image.
 * The first guarded call installs a panic hook that suppresses payloads within
 * this ABI and preserves the prior embedding hook outside it. The embedding app
 * must not replace the hook afterwards. Already-unwinding calls are refused.
 * Abort, OOM and invalid non-null pointers cannot be recovered by this API.
 * Foundation validation uses synthetic fixtures; bounded parsing is not a product security audit.
 */
enum {
    KL_OK = 0, KL_INVALID_ARGUMENT = 1, KL_INVALID_HANDLE = 2, KL_LOCKED = 3,
    KL_STALE_EPOCH = 4, KL_AUTHENTICATION_FAILED = 5, KL_INVALID_DATABASE = 6,
    KL_UNSUPPORTED_FORMAT = 7, KL_BUFFER_TOO_SMALL = 8, KL_RESOURCE_LIMIT = 9,
    KL_CONFLICT = 10, KL_NOT_FOUND = 11, KL_INVALID_KEY_FILE = 12,
    KL_STORAGE_UNAVAILABLE = 13, KL_RECOVERY_REQUIRED = 14, KL_COMMIT_UNCERTAIN = 15,
    KL_BACKUP_FAILED = 16, KL_EXTERNAL_MODIFICATION = 17,
    KL_INTERNAL = 255
};
enum { KL_CREDENTIAL_PASSWORD = 1, KL_CREDENTIAL_KEY_FILE = 2 };

typedef struct { uint64_t handle; uint64_t epoch; } KlSessionToken;
/* One-shot capability from typed prepare_entry_website. At most one pending
 * ticket per host; a later prepare replaces it. lock/close/destroy revoke it.
 * Caller runs this bounded field handoff on the OS launch thread (no crypto/IO).
 * Callback runs synchronously at most once, with borrowed UTF-8 <=8192 bytes;
 * do not retain its pointer or unwind. Rust zeroizes bytes after callback return.
 * Callback may re-enter this ABI (no ticket/Core lock is held); it must perform
 * platform generation/session/revision checks immediately before OS launch.
 * Return KL_OK or a documented status; unknown callback status becomes INTERNAL.
 * Ticket is consumed even when callback or authoritative revalidation fails.
 * A mismatching/replayed ticket cannot consume a newer replacement. */
typedef uint32_t (*KlWebsiteConsumer)(void *context, const uint8_t *value,
                                    size_t length, uint64_t revision);
uint32_t kl_website_consume(uint64_t host, KlSessionToken token, uint64_t launch_token,
                            KlWebsiteConsumer consumer, void *context);
#ifdef __APPLE__
/* One opaque context per authenticated Chrome connection. Calls are serialized;
 * close consumes it after the last call. A zero token means no active session.
 * Request UTF-8 JSON <=16 KiB; borrowed reply UTF-8 JSON <=256 KiB. The reply
 * callback may run under the session lock. It must perform only a nonblocking
 * final handoff, cannot reenter Rust, and may not retain borrowed bytes. A false
 * return closes the connection. Rust clears its plaintext frame after return. */
typedef bool (*KlChromeFillReply)(void *context, const uint8_t *reply, size_t length);
void *kl_chrome_fill_connection(void);
void kl_chrome_fill_close(void *connection);
/* Prepare and consume include the browser observation revision and isolated
 * document witness alongside the origin and document. A change to either
 * observation invalidates the pending Rust offer. Finish acknowledges an
 * already delivered credential by request ID, once. Rust publishes the
 * receipt only if the original session and vault revision are still current. */
uint32_t kl_chrome_fill_request(void *connection, uint64_t host, KlSessionToken token,
    const uint8_t *request, size_t length, KlChromeFillReply reply, void *context);
#endif
typedef struct { uint64_t epoch; uint32_t unlocked; uint32_t reserved; } KlSessionStatus;
/* Interactive field transport limits. Larger stored fields remain preserved;
 * UI adapters must reject new inputs beyond these bounds, never truncate them. */
enum { KL_FIELD_VALUE_MAX_UTF8_BYTES = 8192, KL_FIELD_NAME_MAX_UTF8_BYTES = 4096 };

/* V6 selected-entry metadata/explicit field value and whole-document search.
 * Detail JSON <=256 KiB, field JSON <=64 KiB, search <=2 MiB; UTF-8, no partial output.
 * Same size probe/error contract.
 * detail: {epoch,revision,id,fields:[{name,protected,empty}],tags:[string],
 * location:null|{group,name,recycled},icon:null|{kind:"built_in",index}
 * |{kind:"custom_png",base64}}. Custom PNG <=128 KiB; NEVER field values.
 * empty is a read-only boolean; fields remain available to explicit field reads and editing.
 * field: {epoch,revision,value}; secret, clear caller copies promptly; never log.
 * field value <=8192 UTF-8 bytes; no truncation, oversized value RESOURCE_LIMIT.
 * search: EntryPage schema; unprotected title/username/URL only, never password.
 * Query <=4096 bytes, offset/limit operate on all matches, limit=1..100.
 * id<=256 bytes, field name<=4096; no state mutation. Consumers revalidate epoch
 * plus UI generation/selection before rendering any result after lock/revoke.
 * Core checks epoch/revision after model work. BufferTooSmall is a fresh query,
 * not a pinned snapshot. Clear local selected fields on lock, close or selection.
 */
uint32_t kl_entry_detail(uint64_t host, KlSessionToken token, const uint8_t *id,
    size_t id_len, uint8_t *buffer, size_t capacity, size_t *out_len);
uint32_t kl_entry_field(uint64_t host, KlSessionToken token, const uint8_t *id,
    size_t id_len, const uint8_t *field, size_t field_len,
    uint8_t *buffer, size_t capacity, size_t *out_len);
/* TOTP code for an entry's stored `otp` field, JSON {epoch,revision,code,digits,
 * period,expires_in} <=1024 bytes. The URI, secret and label never leave Core.
 * Supports standard otpauth://totp/ URI with SHA-1/SHA-256/SHA-512 and 6/8
 * digits; HOTP/counter, missing fields and malformed URIs are refused. A zero
 * unix_seconds uses the system clock; a nonzero value is for synthetic tests and
 * must be supplied by a trusted caller. Unknown query parameters are ignored but
 * the stored URI is never normalized or rewritten. Check epoch/revision and the
 * UI selection before rendering; clear the displayed code on lock/revoke.
 * Same buffer/zero-length-on-failure contract as kl_entry_field. */
uint32_t kl_entry_totp(uint64_t host, KlSessionToken token, const uint8_t *id,
    size_t id_len, uint64_t unix_seconds, uint8_t *buffer, size_t capacity,
    size_t *out_len);
/* Select an unambiguous QR detection from a bounded JSON string array. */
uint32_t kl_totp_image_payload_index(const uint8_t *candidates, size_t len, size_t *index);
/* Validate a pasted otpauth://totp/ URI without a session or code generation.
 * JSON <=1024: {valid:false} or {valid:true,algorithm,digits,period}. The URI,
 * secret and label never occur in the response. Malformed/unrecognized values
 * return valid:false; input >4096 bytes is RESOURCE_LIMIT and produces no output.
 * Same buffer/zero-length-on-failure contract as kl_entry_field. */
uint32_t kl_totp_validate(const uint8_t *uri, size_t uri_len, uint8_t *buffer,
    size_t capacity, size_t *out_len);
/* Session-bound password generator, secret JSON {epoch,revision,value,entropyBits} <=1024
 * bytes. Length8..128, classes is a nonempty OR of flags below; unknown bits and
 * exclude_similar outside0/1 rejected. Every selected class appears. OS secure
 * entropy only; failures/excessive rejection have no fallback. No model mutation.
 * Same buffer/zero-length-on-failure contract as entry_field. Every successful
 * call/size probe generates a fresh ephemeral value; probes do not pin secrets.
 * Clear caller copies and reject late results after lock/revoke/UI cancellation.
 * entropyBits is a conservative policy-based lower bound, not a security guarantee.
 * Core rechecks epoch/revision after generation. ABI13 retains this earlier layout.
 */
enum { KL_PASSWORD_UPPERCASE=1, KL_PASSWORD_LOWERCASE=2, KL_PASSWORD_DIGITS=4, KL_PASSWORD_SYMBOLS=8 };
uint32_t kl_password_generate(uint64_t host, KlSessionToken token, uint32_t length,
    uint32_t classes, uint32_t exclude_similar, uint8_t *buffer, size_t capacity, size_t *out_len);
/* ABI8: excluded is an optional printable ASCII byte sequence (<=96 bytes); listed
 * characters are removed from the selected alphabet before entropy is read.
 * If a selected class becomes empty, INVALID_ARGUMENT is returned with no
 * secret output. Null is allowed only when excluded_len is zero. */
uint32_t kl_password_generate_ex(uint64_t host, KlSessionToken token, uint32_t length,
    uint32_t classes, uint32_t exclude_similar, const uint8_t *excluded, size_t excluded_len,
    uint8_t *buffer, size_t capacity, size_t *out_len);
/* ABI9: six to twelve independent words from the bundled, fixed EFF 7776-word
 * list, selected with unbiased OS CSPRNG sampling and joined by spaces.
 * Same session, revocation, ephemeral secret JSON and failure contract as the
 * random-password generator. No model mutation or retained secret. */
uint32_t kl_password_phrase_generate(uint64_t host, KlSessionToken token, uint32_t word_count,
    uint8_t *buffer, size_t capacity, size_t *out_len);
/* Attachment metadata only, paged1..100; {epoch,revision,total,offset,attachments:[{name,bytes}]}.
 * No bytes returned to UI. Secret export and mutation require exact revision.
 */
uint32_t kl_entry_attachments(uint64_t host, KlSessionToken token, const uint8_t *id, size_t id_len,
    uint64_t offset, uint32_t limit, uint8_t *buffer, size_t capacity, size_t *out_len);
uint32_t kl_entry_history(uint64_t host, KlSessionToken token, const uint8_t *id, size_t id_len,
    uint64_t offset, uint32_t limit, uint8_t *buffer, size_t capacity, size_t *out_len);
/* History list: {epoch,revision,total,offset,history:[{index,modified,fields,attachments}]}
 * UTC ISO timestamps/metadata only. limit1..100; detail and secret field reads
 * require the exact list revision, otherwise CONFLICT. JSON <=64KiB, ids<=256,
 * field names<=4096; field values<=8192 UTF8 bytes; same buffer/error contract.
 * All consumers discard late results on lock, close and selection change.
 */
uint32_t kl_history_detail(uint64_t host, KlSessionToken token, const uint8_t *id, size_t id_len,
    uint64_t index, uint64_t revision, uint8_t *buffer, size_t capacity, size_t *out_len);
uint32_t kl_history_field(uint64_t host, KlSessionToken token, const uint8_t *id, size_t id_len,
    uint64_t index, uint64_t revision, const uint8_t *field, size_t field_len,
    uint8_t *buffer, size_t capacity, size_t *out_len);

uint32_t kl_entries_search(uint64_t host, KlSessionToken token, const uint8_t *query,
    size_t query_len, uint64_t offset, uint32_t limit,
    uint8_t *buffer, size_t capacity, size_t *out_len);
uint32_t kl_abi_version(void);
/* V32 effect instructions (design.md phase 1). input is UTF-8 JSON (Intent or
 * EffectResult, <= 256 KiB). capacity must be >= KL_EFFECT_STEP_MAX or the call
 * fails with BufferTooSmall before any state change; never retry a successful
 * call. Output is one JSON Step. Tokens are opaque: return them unchanged. */
#define KL_EFFECT_STEP_MAX ((size_t)1048576)
uint32_t kl_submit_intent(const uint8_t *input, size_t input_len,
    uint8_t *buffer, size_t capacity, size_t *out_len);
uint32_t kl_complete_effect(const uint8_t *input, size_t input_len,
    uint8_t *buffer, size_t capacity, size_t *out_len);
/* V30: adopt a complete candidate source and retire the exact old host.
 * previous=0 means the first selection. Failure preserves the previous host.
 * Success consumes previous and revokes all its sessions and capabilities. */
uint32_t kl_adopt_vault_source(uint64_t candidate, uint64_t source, uint64_t previous);

/* Scoped file selection. Rust holds the candidate until commit succeeds.
 * Commit compares the current host and retires the exact previous host.
 * Discard closes only an unpublished candidate. Revoke also fences further
 * file effects. A nonzero candidate_host requires the exact pending owner.
 * The callback is synchronous, must not unwind or re-enter
 * this selection API, and must not retain the supplied context. */
typedef uint32_t (*KlScopedSelectionEffect)(void *context);
uint32_t kl_scoped_selection_begin(uint64_t *out_ticket);
/* Scoped probe callbacks borrow context synchronously and do not unwind.
 * header writes at most 12 bytes and sets count. identify writes 32 bytes.
 * A stored expected identity forbids creating a missing locator record.
 * Revocation between steps rejects the candidate. */
typedef bool (*KlSelectionHeader)(void *, uint8_t *header, size_t *count);
typedef bool (*KlSelectionIdentity)(void *, bool create, uint8_t *identity);
uint32_t kl_scoped_selection_inspect(uint64_t ticket, const uint8_t *expected,
    KlSelectionHeader header, KlSelectionIdentity identify, void *context);
/* source and optional expected are 32-byte stable locator identities. */
uint32_t kl_scoped_selection_ready(uint64_t ticket, const uint8_t *source, const uint8_t *expected);
/* An optional creation receipt belongs to its own host, distinct from previous. */
uint32_t kl_scoped_selection_prepare(uint64_t ticket, uint64_t previous,
    uint64_t creation_host, uint64_t creation_request,
    uint64_t creation_registration, uint64_t *out_host);
/* Execute on a worker. Effects synchronously borrow their context; the
 * adapter schedules CURRENT, RELEASE_CREATION and PUBLISH on its owner thread.
 * SOURCE returns the registered handle. READ_LOCATION/RESTORE_WRITER report
 * availability. Scoped probes distinguish an unavailable scope from read-only.
 * PUBLISH compares the current host in kl_scoped_selection_commit before
 * transferring the OS handles; its writable input is decided by Core. */
typedef struct { uint64_t source; bool available; bool writable; } KlSelectionAccessFacts;
/* KL_SELECTION_CURRENT is decided by Rust and no longer sent to the platform. */
enum { KL_SELECTION_CURRENT = 1, KL_SELECTION_RELEASE_CREATION, KL_SELECTION_SOURCE,
    KL_SELECTION_READ_LOCATION, KL_SELECTION_STORE_LOCATION, KL_SELECTION_ATTACH_AUTH,
    KL_SELECTION_RESTORE_WRITER, KL_SELECTION_PROBE_SCOPED, KL_SELECTION_PROBE_DIRECT,
    KL_SELECTION_PUBLISH, KL_SELECTION_CLOSE_CREATION, KL_SELECTION_DROP_GRANTS, KL_SELECTION_RETIRED };
typedef uint32_t (*KlSelectionAccessEffect)(void *, uint32_t, uint64_t, KlSelectionAccessFacts *);
/* Cleanup attempts every withdrawal, even after failed admission, and
 * returns the first unconfirmed withdrawal before the original outcome. */
/* Lock all sessions, or detach only the native presentation of an already
 * revoked exact unlock. All required effects are attempted synchronously on
 * the owner thread, even after a cleanup error. Full lock revokes the Rust
 * session before the first native effect. The callback borrows context. */
enum { KL_LOCK_SELECTION = 1, KL_LOCK_RECOVERY_CLEANUP, KL_LOCK_INVALIDATE_WORK,
    KL_LOCK_RESTORE_SCOPE, KL_LOCK_CREATION_SCOPE, KL_LOCK_HIDE_SESSION, KL_LOCK_CLIPBOARD,
    KL_LOCK_ORDINARY_UNLOCK, KL_LOCK_RECOVERY_READ, KL_LOCK_EDITING_AUTHORIZATION,
    KL_LOCK_ATTACHMENT_READ, KL_LOCK_ATTACHMENT_OUTPUT, KL_LOCK_DROP_SOURCE };
typedef uint32_t (*KlWindowLockEffect)(void *, uint32_t step);
/* A missing exact registration is already retired. Other failures are retryable. */
uint32_t kl_scoped_release_status(uint32_t status);
uint32_t kl_scoped_authority_release_status(uint32_t status);
uint32_t kl_scoped_selection_publish(uint64_t ticket, uint64_t source, uint64_t current,
    KlWindowLockEffect effect, void *context);
uint32_t kl_scoped_window_lock(uint64_t host, bool full, KlWindowLockEffect effect, void *context);
/* Select from observed OS grants; this choice does not itself grant access. */
enum { KL_ORIGINAL_FILE_UNAVAILABLE, KL_ORIGINAL_FILE_DIRECTORY, KL_ORIGINAL_FILE_SELECTED };
uint32_t kl_scoped_choose_original_file(bool directory_available, bool file_available,
    bool file_writable, bool require_write);
/* Report whether retirement was attempted for a stale rendered token.
 * Effects and context follow the same synchronous contract as window lock. */
uint32_t kl_scoped_reconcile_window_session(uint64_t host, KlSessionToken rendered,
    KlWindowLockEffect effect, void *context, bool *attempted);
/* Gate installation of session grants on confirmed prior withdrawal. */
uint32_t kl_scoped_session_admission(uint64_t host);
/* Observed is the native fact that this exact session owns the active view.
 * An admitted retry can match after the view has been hidden. Only failed
 * effects are retried. Matched is false for an unrelated receipt. */
uint32_t kl_scoped_session_withdraw(uint64_t host, KlSessionToken token, bool observed,
    KlWindowLockEffect effect, void *context, bool *matched);
/* Final disposal of a native window. Returns an unconfirmed withdrawal even
 * when the Core host was successfully destroyed. */
uint32_t kl_scoped_window_destroy(uint64_t host, KlWindowLockEffect effect, void *context);
uint32_t kl_scoped_withdrawal_outcome(uint32_t primary, uint32_t first, uint32_t second);
typedef uint32_t (*KlSelectionRelease)(void *, uint32_t step);
/* Synchronous borrowed candidate effects. Failed replacement leaves out_ticket zero.
 * A failed preparation is forwarded only after its exact resources are withdrawn. */
uint32_t kl_scoped_replace_selection(uint64_t previous, uint64_t candidate, KlSelectionRelease release,
    void *context, uint64_t *out_ticket);
uint32_t kl_scoped_prepared_selection(uint64_t ticket, bool prepared, KlSelectionRelease release, void *context);
uint32_t kl_scoped_selection_finish(uint64_t ticket, uint32_t result,
    KlSelectionRelease release, void *context);
/* Borrowed synchronous effects for an already published creation.
 * LOOKUP returns OK for an identical prepared reference, NOT_FOUND for a
 * fresh grant, STALE_EPOCH for an incompatible one. All other effects return
 * status only. On failure, withdraw only capabilities for this receipt. */
enum { KL_CREATED_LOOKUP = 1, KL_CREATED_BOOKMARK, KL_CREATED_BIND,
       KL_CREATED_INSPECT, KL_CREATED_PUBLISH, KL_CREATED_WITHDRAW };
uint32_t kl_scoped_created_location(uint64_t host, uint64_t request, uint64_t registration,
    uint32_t (*effect)(void *, uint32_t), void *context);
/* A ticket admits one activation. A competing activation or preparation
 * returns KL_CONFLICT without operating on the first activation's grants. */
uint32_t kl_scoped_selection_activate(uint64_t ticket, uint64_t previous, bool capacity,
    uint64_t creation_host, uint64_t creation_request, uint64_t registration,
    KlSelectionAccessEffect effect, void *context);
uint32_t kl_scoped_selection_commit(uint64_t ticket, uint64_t source, uint64_t current);
uint32_t kl_scoped_selection_discard(uint64_t ticket);
uint32_t kl_scoped_selection_revoke(uint64_t ticket);
/* Full source withdrawal. A non-empty opaque selection matches an exact failed
 * release; no identifier allows retrying this host's pending withdrawal.
 * Exact retry returns KL_NOT_FOUND if the pending selection differs. Host zero
 * supports native cleanup without a stored retry record or selection. */
enum { KL_DEPART_TERMINATE, KL_DEPART_RELEASE, KL_DEPART_WINDOW_CLOSE, KL_DEPART_RETRY };
uint32_t kl_scoped_source_departure(uint64_t host, const uint8_t *selection, size_t len,
    uint32_t mode, KlWindowLockEffect effect, void *context, bool *notify);
/* Startup close is eligible only before the workspace owns any work. */
uint32_t kl_close_startup_window(uint64_t host, bool conflict_exit, bool workspace_presented,
    bool has_source_or_candidate, KlWindowLockEffect effect, void *context);
uint32_t kl_scoped_source_retire(uint64_t host, const uint8_t *selection, size_t len);
uint32_t kl_scoped_source_retry_retirement(uint64_t host, const uint8_t *selection,
    size_t len, uint8_t platform_idle);
uint32_t kl_scoped_selection_effect(uint64_t ticket, uint64_t candidate_host,
    KlScopedSelectionEffect effect, void *context);

/* V29: set navigation availability for the app's private metadata directory.
 * Disabling atomically clears saved locations and retires old imports. */
uint32_t kl_set_workspace_navigation_enabled(const uint8_t *directory, size_t len, uint32_t previous, uint32_t enabled, uint32_t *out_clear_legacy);
/* Import the v2 snapshot first. Query v1 only if v2 returns KL_NOT_FOUND.
 * Callback borrows the output and writes the actual bounded size. */
typedef uint32_t (*KlLegacyFavoritesSnapshot)(void *, uint32_t, uint8_t *, size_t, size_t *);
uint32_t kl_select_legacy_favorites(KlLegacyFavoritesSnapshot, void *context,
    uint8_t *out, size_t capacity, size_t *out_len);
/* Parse a historical macOS navigation snapshot and select the first matching
 * source. Output is the JSON location or null. Input is bounded to 8192 bytes. */
uint32_t kl_select_legacy_navigation(const uint8_t *payload, size_t length,
    const uint8_t *source_id32, uint8_t *out, size_t capacity, size_t *out_len);
/* A visible settings window activates a presentation; closing retires only that
 * presentation. The receipt is the UTF-8 operation for the latest confirmed
 * write, or zero bytes. Inputs and outputs are disjoint and bounded to 128 bytes. */
uint32_t kl_preferences_window_visibility(const uint8_t *presentation, size_t length, uint32_t visible);
uint32_t kl_preferences_window_receipt(const uint8_t *presentation, size_t length,
    uint8_t *out, size_t capacity, size_t *out_len);
/* Read/write the opaque backup location reference. An empty reference selects the
 * application default. KL_NOT_FOUND on read requests migration of a legacy store.
 * KL_COMMIT_UNCERTAIN indicates that the reference's durability is unconfirmed.
 * migrate_only=1 never replaces an existing selection. Inputs and outputs may not alias. */
uint32_t kl_backup_location_read(const uint8_t *directory, size_t directory_len,
                                 uint8_t *buffer, size_t capacity, size_t *out_len);
/* Borrow the legacy OS preference only if no authoritative record exists.
 * The callback fills at most capacity bytes and sets its length. Zero bytes
 * with KL_OK is the previous default. An optional fresh selection_state tracks
 * uncertainty from the first import. All borrows are synchronous. */
typedef uint32_t (*KlLegacyBackupLocation)(void *, uint8_t *, size_t, size_t *);
uint32_t kl_backup_location_open(const uint8_t *directory, size_t directory_len, void *selection_state,
    KlLegacyBackupLocation legacy, void *context, uint8_t *out, size_t capacity, size_t *out_len);
uint32_t kl_backup_location_write(const uint8_t *directory, size_t directory_len,
                                  const uint8_t *reference, size_t reference_len, uint32_t migrate_only);

/* Encode and decode the durable external backup reference. Buffers must be
 * disjoint. The decoder lends UTF-8 path and opaque grant to emit for the call.
 * A NULL grant reports an invalid reference, with a displayable path if known. */
typedef void (*KlBackupReferenceFields)(void *, const uint8_t *, size_t, const uint8_t *, size_t);
uint32_t kl_backup_reference_encode(const uint8_t *path, size_t path_len,
    const uint8_t *bookmark, size_t bookmark_len, uint8_t *out, size_t capacity, size_t *out_len);
uint32_t kl_backup_reference_decode(const uint8_t *data, size_t len, KlBackupReferenceFields emit, void *context);

/* Backup selection and lease ordering. The host coordinates OS references
   under its platform mutex. Observe 0 for unchanged, 1 for unavailable, 2 for available.
   Dispose only after all transitions have returned. */
enum {
    KL_BACKUP_SELECTION_SNAPSHOT = 0,
    KL_BACKUP_SELECTION_BEGIN_CHANGE = 1,
    KL_BACKUP_SELECTION_CANCEL_CHANGE = 3,
    KL_BACKUP_SELECTION_ACQUIRE = 4,
    KL_BACKUP_SELECTION_ACQUIRE_IDLE = 5,
    KL_BACKUP_SELECTION_CHECK = 6,
    KL_BACKUP_SELECTION_RELEASE = 7
};
uint32_t kl_backup_selection_create(void **state);
void kl_backup_selection_dispose(void *state);
/* A live change ticket admits each synchronous callback once. Rust calls
 * persist only after prepare confirms the exact directory and only publishes
 * the generation after persistence succeeds. End an abandoned picker using
 * CANCEL_CHANGE with its original ticket. Callbacks must not be retained. */
typedef uint32_t (*KlBackupSelectionEffect)(void *context);
uint8_t kl_backup_selection_can_change(const void *state);
uint32_t kl_backup_selection_finish_change(void *state, uint64_t ticket,
    KlBackupSelectionEffect prepare, KlBackupSelectionEffect persist, void *context);
/* Settings receipt is recorded only when the scoped Rust commit succeeds. */
uint32_t kl_backup_settings_receipt(const uint8_t *presentation, size_t length, uint64_t generation,
    uint8_t *out, size_t capacity, size_t *out_len);
/* Cancels the exact reservation and releases preference-write admission. */
uint32_t kl_backup_settings_cancel(void *state, uint64_t ticket,
    const uint8_t *presentation, size_t presentation_len);
/* Match the exact settings identity before retiring the ticket. Supply both
 * callbacks to submit a directory, or neither to finish a cancelled selection.
 * A cancelled selection does not publish a settings receipt. */
uint32_t kl_backup_settings_finish_change(void *state, uint64_t ticket,
    const uint8_t *presentation, size_t presentation_len,
    const uint8_t *operation, size_t operation_len,
    KlBackupSelectionEffect prepare, KlBackupSelectionEffect persist, void *context);
/* No lease or new change may use an uncertain reference. If needed, Rust calls
 * readback to adopt the exact durable reference and publish a fresh generation.
 * A failed readback keeps the selection unavailable and is safe to retry. */
typedef uint32_t (*KlBackupSelectionReadback)(void *context, bool initial_import);
/* A successful settings reservation is also retired when its window closes
 * or is replaced. Disposing the selection invalidates its borrowed state. */
uint32_t kl_backup_settings_begin(void *state, const uint8_t *presentation, size_t length,
    const uint8_t *operation, size_t operation_len, KlBackupSelectionReadback readback,
    void *context, uint64_t *ticket);
/* Apply an immediate settings change. Rust releases its reservation on failure.
 * Both contexts must live for the entire synchronous call. */
uint32_t kl_backup_settings_apply(void *state,
    const uint8_t *presentation, size_t presentation_len,
    const uint8_t *operation, size_t operation_len,
    KlBackupSelectionReadback readback, void *readback_context,
    KlBackupSelectionEffect prepare, KlBackupSelectionEffect persist, void *effect_context);
/* Supply reference bytes read or written synchronously. During finalization
 * Rust stages the reference and publishes it with the successful generation.
 * Empty bytes represent the private default. A failed read reports no value. */
uint32_t kl_backup_selection_observe_reference(void *state, const uint8_t *reference, size_t len);
typedef void (*KlBackupSelectionPresentation)(void *, bool, const uint8_t *, size_t, bool, uint64_t);
uint32_t kl_backup_selection_presentation(void *state, KlBackupSelectionPresentation emit, void *context);
uint32_t kl_backup_selection_recover(void *state, KlBackupSelectionReadback readback, void *context);
/* Reconcile uncertainty before admitting a change. On failure ticket is untouched. */
uint32_t kl_backup_selection_reserve_change(void *state, KlBackupSelectionReadback readback,
    void *context, uint64_t *ticket);
/* Borrow the committed selection for exactly one synchronous action.
 * A failed read retires the provisional lease. The action reports scope facts;
 * Rust retires the lease and updates availability before returning. */
enum { KL_BACKUP_SCOPE_AVAILABLE = 1, KL_BACKUP_SCOPE_UNAVAILABLE,
       KL_BACKUP_SCOPE_ACTION_FAILED_WITH_GRANT };
uint32_t kl_backup_selection_with_lease(void *state, uint64_t expected, bool only_when_idle,
    KlBackupSelectionEffect read_committed, KlBackupSelectionEffect perform, void *context);
uint32_t kl_backup_selection_transition(void *state, uint32_t action,
    uint64_t expected, uint32_t observation, uint64_t *generation, uint32_t *available);

/* V28: check up to the first 12 bytes of a candidate KDBX file before replacing
 * the current source. Does not authenticate or create any session or handle. */
uint32_t kl_vault_check_header(const uint8_t *encrypted, size_t len);
uint32_t kl_host_create(uint64_t *out_host);
uint32_t kl_host_destroy(uint64_t host);
uint32_t kl_host_lock_all(uint64_t host);
/* OS session-lock event. Revoke in-flight work for all current vault hosts
 * and retain the ciphertext sources for same-file unlock. A host already
 * destroyed during delivery needs no further action. Returns KL_OK only if
 * all remaining hosts confirm retirement. */
uint32_t kl_system_lock_sessions(void);
/* Lock live sessions, then call the platform's clipboard withdrawal exactly
 * once, even if retiring a host returned an error. The callback is borrowed. */
typedef bool (*KlSystemClipboardClear)(void *context);
uint32_t kl_system_lock_sessions_with_clipboard(KlSystemClipboardClear clear, void *context);
/* Lock every session but retain source handles and bounded ciphertext so the
 * same selected file can be unlocked again. Read bindings/bookmarks stay valid.
 * Use kl_host_lock_all for a full close that also removes sources. */
/* Read-only lifecycle snapshot for the typed FRB bridge; same JSON contract as
 * the Swift snapshot channel, bounded output. */
uint32_t kl_host_snapshot(uint64_t host, uint8_t *buffer, size_t capacity, size_t *out_len);
uint32_t kl_host_lock_sessions(uint64_t host);
/* V4: non-destructive bounded lifecycle invalidation polling, UTF-8 JSON.
 * No entry fields/paths/bookmarks/credentials occur in these responses. Max 64 KiB.
 * Same buffer/probe/error contract as entries_page; no partial writes. A probe
 * neither drains events nor pins a snapshot. Retry BUFFER_TOO_SMALL with a bound.
 * Cursor {0,0} bootstraps with resync_required=true; fetch snapshot to recover.
 * Snapshot schema: {cursor:{stream,sequence}, generation,
 *   sessions:[{handle,epoch,unlocked,source:null|u64}],
 *   sources:[{handle,epoch,has_snapshot,read_pending}]}.
 * Events schema: {cursor,watermark,resync_required,events:[{sequence}]}.
 * Events are invalidation hints, NOT deltas. Refresh authoritative snapshot after
 * changes. Snapshot + cursor are captured under one Rust mutex. Retention: 256
 * events/host; limit=1..64. Each reader owns its cursor; no subscriber registry,
 * acknowledgement, callback or blocking wait. Poll only while consumer is active.
 * If backlog was evicted, events=[], resync_required=true; discard local state and
 * install a new snapshot before resuming from its cursor. Never just acknowledge
 * the watermark. cursor is the last delivered event; watermark is current tail.
 * Foreign stream -> INVALID_HANDLE, future sequence or invalid limit -> INVALID_ARGUMENT.
 * Sequence is opaque/monotonic, may skip values, never persists or wraps.
 * lock_all keeps stream/journal but clears sources/sessions and bumps generation.
 * Destroyed host -> INVALID_HANDLE; no terminal event is required. Consumers must
 * clear local views on this error. Old query/snapshot results can arrive after
 * revocation: serialize consumer updates and revalidate stream/sequence/generation
 * and session epoch against current Rust state before displaying retained results.
 * This polling ABI does not implement a Flutter event bridge or cross-process sync.
 */
typedef struct { uint64_t stream; uint64_t sequence; } KlHostCursor;
uint32_t kl_host_snapshot(uint64_t host, uint8_t *buffer, size_t capacity, size_t *out_len);
uint32_t kl_host_events(uint64_t host, KlHostCursor after, uint32_t limit,
    uint8_t *buffer, size_t capacity, size_t *out_len);
/* V5: safe write restrictions for this exact unlocked session epoch. No write API.
 * Caller-owned JSON <=2 KiB: {epoch,revision,can_save,read_only_reasons:[string]}.
 * Reason codes: writer_unavailable, format_not_fully_validated, unmodeled_data,
 * ambiguous_keys, unresolved_references, no_storage_source, read_only_source,
 * write_permission_required. Reasons are coarse, never XML names/keys/paths/fields.
 * Default reader always returns can_save=false. The opt-in local extension can
 * report true only for its qualified codec plus a live scoped source binding.
 * Passing a format check alone does not grant storage or OS write permission. Query does not mutate state or emit events.
 * Old epoch -> STALE_EPOCH; current locked epoch -> LOCKED; revoked/foreign/closed
 * handles -> INVALID_HANDLE. Same zero-output/short-buffer/probe rules as entries_page.
 * A successful result can arrive after lock/revoke: validate epoch/current Rust state
 * and consumer operation generation before displaying it. Discard on lock/shutdown.
 */
uint32_t kl_session_write_status(uint64_t host, KlSessionToken token,
    uint8_t *buffer, size_t capacity, size_t *out_len);
/* AUTHENTICATION_FAILED covers wrong credentials OR header authentication failure. */
uint32_t kl_vault_unlock(uint64_t host, const uint8_t *encrypted, size_t encrypted_len,
                         const uint8_t *password, size_t password_len, KlSessionToken *out_token);
/* V2: credential_flags is the nonzero OR of KL_CREDENTIAL_*.
 * Missing components require NULL + length 0. A present empty password is distinct
 * from a missing password and may use NULL + length 0 with PASSWORD set.
 * Keyfile-only uses KEY_FILE without PASSWORD. Empty keyfiles are INVALID_KEY_FILE.
 * Password is UTF-8; keyfile is binary. Limits: password 4096 B, keyfile 1 MiB.
 * INVALID_KEY_FILE includes malformed XML/bad v2 checksum; a valid wrong keyfile
 * returns AUTHENTICATION_FAILED. Input borrows, zeroed failed output and generation
 * revocation are identical to kl_vault_unlock. No credentials survive in a session.
 */
uint32_t kl_vault_unlock_with_keyfile(uint64_t host, const uint8_t *encrypted, size_t encrypted_len,
    const uint8_t *password, size_t password_len, const uint8_t *keyfile, size_t keyfile_len,
    uint32_t credential_flags, KlSessionToken *out_token);
/* V3: Native read-only capability binding. URLs/bookmarks never cross the ABI.
 * Create a source, begin a read ticket BEFORE native I/O, publish encrypted bytes,
 * then unlock the Rust-owned StorageProvider snapshot using V2 credential rules.
 * Tickets are single-use after successful publish; a newer begin supersedes the
 * older read. Publish checks the KDBX version header before accepting the bytes.
 * Cancel on I/O or format failure. Unlock while a read is pending returns CONFLICT;
 * unpopulated is NOT_FOUND.
 * Every accepted refresh invalidates previous source sessions, including same bytes.
 * Revoke invalidates its sessions, pending reads and in-flight unlock publication.
 * Session lock cancels its source's pending reads/unlocks; lock_all/destroy remove
 * all source registrations. Re-register after lock_all. Revoked late tickets return
 * STALE_EPOCH; revoked session/source handles return INVALID_HANDLE. Output is zero
 * on every failure. Version is opaque/process-local, never persisted.
 * Caps/host: 64 sources, 4 sources with pending tickets, 64 MiB cached encrypted
 * snapshots (32 MiB each). These are NOT total process/decoded model memory limits.
 * No write/commit function exists. Native callers MUST wire capability revocation
 * synchronously to source_revoke; Rust cannot observe platform permission changes.
 */
typedef struct { uint64_t source; uint64_t request; } KlSourceReadTicket;
uint32_t kl_source_create(uint64_t host, uint64_t *out_source);
uint32_t kl_source_read_begin(uint64_t host, uint64_t source, KlSourceReadTicket *out_ticket);
uint32_t kl_source_read_cancel(uint64_t host, KlSourceReadTicket ticket);
uint32_t kl_source_read_publish(uint64_t host, KlSourceReadTicket ticket,
    const uint8_t *encrypted, size_t encrypted_len, uint64_t *out_version);
/* Synchronous scoped read. Core begins the ticket before calling read once and
 * cancels it on failure. The callback supplies immutable encrypted bytes valid
 * until kl_source_refresh returns. Returning false is STORAGE_UNAVAILABLE.
 * Revocation during the callback rejects publication. Failed output is zero. */
typedef bool (*KlReadEncryptedSource)(void *context, const uint8_t **out_bytes, size_t *out_len);
uint32_t kl_source_refresh(uint64_t host, uint64_t source, KlReadEncryptedSource read,
    void *context, uint64_t *out_version);
/* Reopening uses one exact metadata version and a synchronous borrowed OS
 * context for all steps. Facts are zero-initialized before every callback.
 * LOOKUP never creates an identity. REMEMBER is a conditional publication.
 * Result codes below describe grant resolution, independently of KL_* status. */
enum { KL_REF_OK, KL_REF_INVALID, KL_REF_STALE, KL_REF_MISSING, KL_REF_UNAVAILABLE,
    KL_REF_CONFLICT, KL_REF_OTHER };
enum { KL_REF_RESOLVE = 1, KL_REF_RESOLVE_ALTERNATE, KL_REF_LOOKUP, KL_REF_IDENTIFY,
    KL_REF_REFRESH, KL_REF_REMEMBER, KL_REF_READ_LOCATION };
typedef struct {
    bool stale;
    bool filename_matches;
    uint8_t identity[32];
} KlGrantFacts;
/* Request one system bookmark at a time. If writable access is eligible,
 * Rust attempts it first and falls back to read-only if issuance fails. */
typedef uint32_t (*KlIssueFileReference)(void *context, bool writable);
uint32_t kl_issue_file_reference(bool writable_eligible, KlIssueFileReference issue, void *context);
typedef uint32_t (*KlGrantEffect)(void *, uint32_t step, KlGrantFacts *facts);
uint32_t kl_reopen_saved_reference(const uint8_t *expected_identity, bool alternate,
    KlGrantEffect effect, void *context);
/* After a confirmed save, read the old version, look up (never create) its
 * identity, request and resolve a fresh grant, then conditionally publish at the
 * exact saved revision. Synchronous borrows and result codes as above. */
uint32_t kl_refresh_saved_reference(const uint8_t *expected_identity, KlGrantEffect effect, void *context);
/* Private source locator records. The caller holds the same exclusive directory
 * lease across the call. All buffers/strings and callbacks are borrowed only
 * synchronously. Identity and optional expected version are exactly 32 bytes.
 * Legacy enumeration takes no identity. Only remember takes fields and an optional version.
 * Read returns KL_NOT_FOUND for absence and reports the actual bounded length.
 * Replace compares the exact prior record (NULL means absent) immediately before
 * publication under the directory lock. Move excludes replacement. Mutations
 * publish within the owner's live fence. Emit borrows verified fields, their 32-byte identity
 * and version. The time is seconds since the 2001 Foundation reference date. A failed call publishes no usable output to the caller. */
enum { KL_LOCATION_LOOKUP = 1, KL_LOCATION_RECENT, KL_LOCATION_RETAIN,
       KL_LOCATION_DETACH, KL_LOCATION_REMEMBER, KL_LOCATION_LEGACY,
       KL_LOCATION_REFRESH_READ, KL_LOCATION_OPENED };
typedef struct {
    const uint8_t *filename;
    size_t filename_length;
    const uint8_t *read_grant;
    size_t read_length;
    const uint8_t *write_grant;
    size_t write_length;
    double opened;
} KlLocationFields;
typedef struct {
    uint32_t (*read)(void *, const char *, uint8_t *, size_t, size_t *);
    uint32_t (*replace)(void *, const char *, const uint8_t *, size_t, const uint8_t *, size_t);
    uint32_t (*move_exclusive)(void *, const char *, const char *);
    uint32_t (*sync_directory)(void *);
    uint32_t (*emit)(void *, const uint8_t *, const KlLocationFields *, const uint8_t *);
} KlLocationStore;
/* REFRESH_READ requires a version and only read_grant/read_length. It preserves
 * the recorded name, directory grant and opened time. OPENED uses all fields;
 * an absent directory grant preserves the previous grant at the expected version. */
uint32_t kl_source_locations(uint32_t operation, const uint8_t *identity, const uint8_t *expected_version,
                             const KlLocationFields *fields, const KlLocationStore *, void *context);

/* Stable locator, supplied by the OS adapter, and one borrowed private metadata
 * store for the entire call. Read fills exactly capacity bytes or returns
 * KL_NOT_FOUND. Create atomically installs one new immutable record and syncs
 * the directory under the live capability. A null create means lookup only.
 * All callback pointers are synchronous borrows. Output is 32 bytes, zero on error. */
typedef uint32_t (*KlReadSourceRecord)(void *, const char *, uint8_t *, size_t);
typedef uint32_t (*KlCreateSourceRecord)(void *, const char *, const uint8_t *, size_t);
uint32_t kl_resolve_source_identity(const uint8_t *locator, size_t length, KlReadSourceRecord read,
    KlCreateSourceRecord create, void *context, uint8_t *out_identity);
/* Published Linux/Android recovery key. The adapter provides the exact
 * canonical path or UTF-8 URI bytes used by the existing format. The locator
 * must be nonempty and at most 1 MiB. The disjoint 32-byte output is zeroed
 * when validation fails. Borrowed for this call only. */
uint32_t kl_document_recovery_identity(const uint8_t *locator, size_t length,
    uint8_t *out_identity);
uint32_t kl_source_revoke(uint64_t host, uint64_t source);
/* Native-known owner for one ordinary FRB unlock, including readonly/no-grant.
 * register captures host/source epoch and generation before dispatch. Every
 * request must pass its attempt to unlock_vault exactly once. Same-source new
 * registration cancels its preceding unclaimed attempt. No lock held over KDF.
 * claim transfers ONLY its exact successfully returned token. close recovers
 * even a successful token whose FRB response was lost; close after claim does
 * not close the transferred session. Foreign tuples never consume an attempt.
 * Source changes, host lock and destroy reject/reclaim late results. */
uint32_t kl_unlock_attempt_register(uint64_t host, uint64_t source, uint64_t *out_attempt);
uint32_t kl_unlock_attempt_claim(uint64_t host, uint64_t source, uint64_t attempt, KlSessionToken token);
uint32_t kl_unlock_attempt_close(uint64_t host, uint64_t source, uint64_t attempt);
/* Epoch-exact cleanup after claim if native presentation adoption fails. */
uint32_t kl_session_close_token(uint64_t host, KlSessionToken token);
/* Window work: capture before an OS call, ask Rust afterwards. Opaque to the platform. */
typedef struct { uint64_t host; uint64_t generation; } KlWorkToken;
uint32_t kl_window_work_token(uint64_t host, KlWorkToken *out_token);
uint32_t kl_window_work_current(uint64_t host, KlWorkToken token);
/* The session a window presents: recorded and checked by Rust only. */
uint32_t kl_window_session_adopt(uint64_t host, KlSessionToken token);
uint32_t kl_window_session_clear(uint64_t host);
uint32_t kl_window_session_is(uint64_t host, KlSessionToken token);
uint32_t kl_session_token_same(KlSessionToken a, KlSessionToken b);
uint32_t kl_source_unlock(uint64_t host, uint64_t source,
    const uint8_t *password, size_t password_len, const uint8_t *keyfile, size_t keyfile_len,
    uint32_t credential_flags, KlSessionToken *out_token);
uint32_t kl_session_status(uint64_t host, uint64_t session, KlSessionStatus *out_status);
/* Metadata-only command witness, no fields/secret projection. Zero on error. */
uint32_t kl_session_revision(uint64_t host, KlSessionToken token, uint64_t *out_revision);
/* Authenticated human-readable DatabaseName as JSON string or null, <= 4 KiB
 * before JSON escaping. Same output/error contract as kl_entries_page.
 * Stale/locked results must be discarded; no filename or secret fields. */
uint32_t kl_session_vault_name(uint64_t host, KlSessionToken token,
    uint8_t *buffer, size_t capacity, size_t *out_len);
uint32_t kl_session_lock(uint64_t host, uint64_t session, KlSessionStatus *out_status);
uint32_t kl_session_close(uint64_t host, uint64_t session);
/* UTF-8 JSON, NOT NUL terminated. limit=1..100. Output contains metadata only.
 * Caller must not use old buffer contents after any failed query/lock.
 * A size probe can become stale; retry if the next query reports BUFFER_TOO_SMALL.
 */
uint32_t kl_entries_page(uint64_t host, KlSessionToken token, uint64_t offset, uint32_t limit,
                          uint8_t *buffer, size_t capacity, size_t *out_len);
/* Same JSON/output contract as kl_entries_page, filtered by entry tag
 * (exact UTF-8, <=128 bytes). */
uint32_t kl_entries_by_tag(uint64_t host, KlSessionToken token,
                           const uint8_t *tag, size_t tag_len, uint64_t offset, uint32_t limit,
                           uint8_t *buffer, size_t capacity, size_t *out_len);

/* Optional formal local-product extension, ABI2. This version adds the selected-file scope.
 * kl_local_abi_version is always present: 0 means extension NOT LINKED; other
 * kl_local_* product functions exist only with local-product. Never link a
 * calling target to a default reader archive. The declarations guarded by
 * KEEPLUNE_LEGACY_WRITE_HARNESS require an independently built synthetic test
 * archive and are absent from the product archive.
 * All calls are synchronous off the UI thread, inputs/FDs/callbacks borrowed only
 * through the full call; do not retain/dup FDs, action thunks or context pointers.
 * FD is a live authorized directory, not OS authority by itself. Native MUST
 * check lease/generation, scope and named identity; bind again on every call.
 * check/publish run synchronously on the originating thread. publish must execute
 * its supplied sealed namespace action exactly once under its grant fence, or
 * refuse WITHOUT executing. No IO/hash/fsync/Core/registry reentry in the fence.
 * io_denied may run under Core/Native locks: latch only. Actual synchronous revoke
 * must occur AFTER complete accessor/lease/scope exit. No async callback dispatch.
 * Core precedes Native publication locks; bulk IO never holds either grant fence.
 * reserved=0. Recovery directory must be private (no group/other access).
 * source_id32: stable random32 stored by Native with its file grant mapping;
 * no path, bookmark, password or key-equivalent input is persisted by this ABI.
 * Formal unlock keeps zeroizing key-equivalent elements in the unlocked codec
 * model for repeated edits; no master-password String or original keyfile is
 * retained there. Lock revokes use/results, not mid-KDF work or every copy at once.
 * UTF8 basename<=255 B, no leading dot/slash/NUL, selected exact spelling retained.
 * Context is host-bound, process-local, max64/image. close/destroy revoke late work.
 * New storage statuses:13 IO unavailable;14 explicit journal/draft recovery needed;
 * 15 original publication may have occurred. Never silently retry/overwrite on15.
 * Swift outer lease failures after a save attempt must preserve15, even after
 * Rust returned success: original publication cannot then be inferred canceled.
 * Failed edit may leave a NEW encrypted draft but never accepts a partial model.
 * Clear caller field JSON/password/keyfile promptly; never log payloads/results.
 * Caller must reject any late view/clipboard work using its own transport epoch.
 */
uint32_t kl_local_abi_version(void);
typedef uint32_t (*KlLocalAction)(void *action_context);
typedef struct {
    void *context;
    uint32_t (*check)(void *context);
    uint32_t (*publish)(void *context, KlLocalAction action, void *action_context);
    void (*io_denied)(void *context);
} KlLocalCallbacks;
/* Scoped original-file IO only. The owner keeps the exact file observation
 * from read through replace. replace stages outside publication and invokes
 * publish exactly once around the namespace operation. Data and callbacks
 * are synchronous borrows. A selected file scope uses descriptor=-1. */
typedef uint32_t (*KlSelectedFileReceive)(void *context, const uint8_t *bytes, size_t length);
typedef uint32_t (*KlSelectedFilePublish)(void *context, KlLocalAction action, void *action_context);
typedef struct {
    void *context;
    uint8_t source_id[32];
    uint32_t (*read)(void *context, KlSelectedFileReceive receive, void *receive_context);
    uint32_t (*replace)(void *context, const uint8_t *bytes, size_t length,
                        KlSelectedFilePublish publish, void *publish_context);
} KlSelectedFileOps;
typedef struct {
    int32_t descriptor;
    uint32_t reserved;
    KlLocalCallbacks callbacks;
    const KlSelectedFileOps *selected_file;
} KlLocalScope;
/* Owned platform capability only; does not save or select backup/recovery policy.
 * writer is the context returned by kl_local_bind, not a Core binding ID.
 * ABI=2 (version 1 rejected), reserved=0; all pointers/callbacks nonnull. Rust retains context once
 * on successful ownership acquisition; release runs once after unregistration
 * and all in-flight calls finish. Failed registration balances any retain.
 * retain/release/provider must be thread-safe. with_scopes invokes action exactly
 * once synchronously on the calling thread; it must await its return, never keep
 * action/action_context, and never invoke either after returning. Both borrowed
 * scopes and their callback contexts remain live until action returns. No FD is
 * duplicated or retained by Rust. Callbacks must not reenter port registration,
 * unregistration or writer lifecycle operations (including publish callbacks).
 * Legal request masks: 3 (vault+recovery), 7 (also backup). Unrequested backup
 * is a descriptor=-1/reserved=0/null-callback scope and is never accessed.
 * Backup-only acquisition failure returns BACKUP_FAILED. Registration requests
 * mask 3 and preflights directory identity without reading the vault or saving.
 * Unregister uses exact host/writer/token/registration, remains valid after lock,
 * and cannot remove a newer grant. Missing registration returns InvalidHandle;
 * mismatched identity returns StaleEpoch. Close/shutdown withdraw providers;
 * in-flight owners may outlive withdrawal but cannot publish with withdrawn
 * leases. Reauthorization requires a new registration. Future typed requests
 * must carry this exact registration ID, never look up only the writer.
 * Actual transactions preserve CommitUncertain after a successful action if
 * platform coordination subsequently fails; capability-only preflight never
 * claims a commit. Port registration is not typed safe_save product migration.
 */
typedef uint32_t (*KlSaveScopeAction)(void *action_context,
    KlLocalScope vault, KlLocalScope recovery, KlLocalScope backup);
enum { KL_SAVE_SCOPE_VAULT = 1, KL_SAVE_SCOPE_RECOVERY = 2, KL_SAVE_SCOPE_BACKUP = 4 };
typedef struct {
    uint32_t abi_version;
    uint32_t reserved;
    void *context;
    void (*retain)(void *context);
    void (*release)(void *context);
    uint32_t (*with_scopes)(void *context, uint32_t requested_scopes,
        KlSaveScopeAction action, void *action_context);
} KlSaveScopePort;
/* A failed preparation does not publish a registration unless its outcome is
 * unconfirmed (KL_INTERNAL or KL_COMMIT_UNCERTAIN). */
uint32_t kl_local_save_port_register(uint64_t host, uint64_t writer,
    KlSessionToken token, KlSaveScopePort port, uint64_t *out_registration);
uint32_t kl_local_save_port_unregister(uint64_t host, uint64_t writer,
    KlSessionToken token, uint64_t registration);

/* Platform-only bounded attachment import. Exact owned save-port identity is
 * mandatory. UTF-8 name and bytes are borrowed synchronously; Rust stores a
 * zeroizing copy, returning a random 64-character token plus trailing NUL.
 * out_token_capacity >=65. No pointer/FD/path is retained. Total staging <=32MiB,
 * <=1024 files, <=8 tokens per atomic workspace. Independent global working-copy
 * budget <=32MiB remains charged through in-flight zeroizing buffer destruction,
 * even when lifecycle revocation clears the staging registry.
 * Failed admission retains tokens;
 * durable candidate acceptance consumes them even if outer transport fails.
 * Tokens are registration/session/epoch bound; revoke, close, lock and shutdown
 * clear staging. In-flight copies are publication-revoked and zeroized on exit.
 * Discard while an action owns a token returns Conflict (cannot cancel a
 * transaction by freeing its input concurrently). No business JSON is accepted.
 */
uint32_t kl_local_stage_attachment(uint64_t host,uint64_t writer,uint64_t session,
    uint64_t epoch,uint64_t registration,const uint8_t *name,size_t name_len,
    const uint8_t *data,size_t data_len,uint8_t *out_token,size_t out_token_capacity);
/* The same staging operation from a borrowed, already-open Unix regular file.
 * Rust bounds and reads the file from offset zero without changing the caller's
 * offset. It verifies the same file metadata before and after the read. Keep
 * the descriptor open until return; it is not retained or closed by Rust.
 * out_size must be writable, aligned, and disjoint from all other buffers.
 * On failure, out_size and the first token byte are zero after output validation.
 */
uint32_t kl_local_stage_attachment_fd(uint64_t host,uint64_t writer,uint64_t session,
    uint64_t epoch,uint64_t registration,const uint8_t *name,size_t name_len,
    int32_t descriptor,uint8_t *out_token,size_t out_token_capacity,size_t *out_size);
/* After reading the descriptor, confirm its platform identity before staging.
 * Confirmation is synchronous and must not retain the descriptor or reenter Core.
 * A failed confirmation returns KL_CONFLICT and publishes no token. */
typedef bool (*KlConfirmAttachmentFile)(void *context);
uint32_t kl_local_stage_attachment_verified_fd(uint64_t host,uint64_t writer,uint64_t session,
    uint64_t epoch,uint64_t registration,const uint8_t *name,size_t name_len,
    int32_t descriptor,uint8_t *out_token,size_t out_token_capacity,size_t *out_size,
    KlConfirmAttachmentFile confirm,void *context);
uint32_t kl_local_discard_staged_attachment(uint64_t host,uint64_t writer,uint64_t session,
    uint64_t epoch,uint64_t registration,const uint8_t *token,size_t token_len);
uint32_t kl_local_discard_all_staged_attachments(uint64_t host,uint64_t writer,
    uint64_t session,uint64_t epoch,uint64_t registration);

#ifdef KEEPLUNE_LEGACY_WRITE_HARNESS
typedef struct {
    const uint8_t *name; size_t name_len;
    const uint8_t *data; size_t data_len;
} KlNewAttachment;
/* create_entry JSON follows kl_local_mutate, <=5MiB; only create_entry accepted.
 * Borrow 0..1024 aligned attachment descriptors and every buffer until return;
 * no pointer or plaintext output retained. NULL array allowed only at count=0;
 * names 1..255 UTF8 bytes, unique safe filenames; empty binary allowed, each
 * binary must fit the codec image envelope (currently 32MiB); aggregate
 * payload/model/work budgets still apply. No per-attachment policy cap or HistoryMaxSize
 * override. Fields/tags/binaries form one recovery candidate and one revision;
 * failure publishes none. Existing epoch, authority, lock/shutdown revocation
 * and KL_INVALID_ARGUMENT/KL_RESOURCE_LIMIT/KL_CONFLICT mappings apply;
 * a removed session after lock_all returns KL_INVALID_HANDLE.
 */
uint32_t kl_local_create_with_attachments(uint64_t host, uint64_t context,
    KlLocalScope recovery, const uint8_t *input, size_t input_len,
    const KlNewAttachment *attachments, size_t attachment_count);
/* Same descriptor/buffer bounds and lifetime as create_with_attachments.
 * JSON <=5MiB: {id:uuid,revision:u64,fields:[bounded local_edit fields],
 * group:null|uuid,tags:null|[string],remove_attachments:[name]}; unknown keys
 * rejected. Missing/null group/tags keeps the current values; [] tags clears.
 * Exact current revision required (KL_CONFLICT otherwise). One candidate,
 * one prior-content history record, one recoverable publication. Explicit
 * removal permits same-name replacement. Validation failure publishes none;
 * lock/shutdown/authority revocation rejects late publication as usual.
 */
uint32_t kl_local_edit_with_attachments(uint64_t host, uint64_t context,
    KlLocalScope recovery, const uint8_t *input, size_t input_len,
    const KlNewAttachment *attachments, size_t attachment_count);
#endif
/* phase:0 clean,1 dirty,2 encoding,3 prepared,4 saving,5 conflict,
 * 6 recovery_required,7 uncertain,8 reopen_required. Never display codes in UI.
 * State is metadata only; authority is the observer's exact revocation cookie.
 */
typedef struct { uint32_t phase; uint32_t reserved; uint64_t revision;
    uint64_t saved_revision; uint64_t authority; } KlLocalState;
#ifdef KEEPLUNE_LEGACY_WRITE_HARNESS
uint32_t kl_local_source_unlock(uint64_t host, uint64_t source,
    const uint8_t *password, size_t password_len, const uint8_t *keyfile,
    size_t keyfile_len, uint32_t flags, KlSessionToken *out_token);
/* Fresh scoped original-file read must equal the formal unlocked session's source.
 * Registers a Core binding, no file modification. out_context/authority zeroed.
 */
uint32_t kl_local_bind(uint64_t host, KlSessionToken token, KlLocalScope vault,
    KlLocalScope recovery, const uint8_t *name, size_t name_len,
    const uint8_t *source_id32, uint64_t *out_context, uint64_t *out_authority);
#endif
#ifdef KEEPLUNE_LEGACY_WRITE_HARNESS
/* At most256 unique fields, value<=1MiB, total decoded names+values<=4MiB.
 * JSON<=5MiB: [{"name":"Title","value":"...","protected":null|true|false}].
 * Additive remove:true accepts any existing standard/custom field, with
 * value:"" and protected:null. Missing/recycled fields are rejected. A removed
 * Title is represented by a missing/null title projection, not a fake field.
 * Replacements and removals form one staged revision and history snapshot;
 * pending results still obey epoch/generation revocation.
 * A successful edit has already durably persisted and verified its recovery
 * ciphertext. Core is Dirty, no in-memory SavePlan is retained by Native.
 */
uint32_t kl_local_edit(uint64_t host, uint64_t context, KlLocalScope recovery,
    const uint8_t *entry, size_t entry_len, const uint8_t *json, size_t json_len);
/* Same field-edit contract plus an optional destination group (<256 bytes);
 * NULL/0 keeps the current parent. Field replacements and the group move form
 * one revision, one history snapshot and one durable recovery candidate. Moving
 * into the recycle bin, a recycled entry, or a missing group is refused. */
uint32_t kl_local_edit_in_group(uint64_t host, uint64_t context, KlLocalScope recovery,
    const uint8_t *entry, size_t entry_len, const uint8_t *group, size_t group_len,
    const uint8_t *json, size_t json_len);
/* Field edits + optional group move + replacement tags in one revision/history.
 * tags_json: ["tag", ...], 0..64 unique UTF-8 tags (empty clears), <=128 bytes each, total
 * <=2048, no semicolon/control characters. Empty fields are accepted when tags
 * are supplied. Same recovery/revocation contract as kl_local_edit. */
/* Edit fields/group/tags and remove existing attachment names in one cloned
 * staged candidate. removals_json is a JSON string array (1..1024 unique
 * names); missing names reject the whole edit before publish. */
uint32_t kl_local_edit_with_removals(uint64_t host, uint64_t context, KlLocalScope recovery,
    const uint8_t *entry, size_t entry_len, const uint8_t *group, size_t group_len,
    const uint8_t *tags_json, size_t tags_json_len,
    const uint8_t *removals_json, size_t removals_json_len,
    const uint8_t *fields_json, size_t fields_json_len);
uint32_t kl_local_edit_with_tags(uint64_t host, uint64_t context, KlLocalScope recovery,
    const uint8_t *entry, size_t entry_len, const uint8_t *group, size_t group_len,
    const uint8_t *tags_json, size_t tags_json_len,
    const uint8_t *fields_json, size_t fields_json_len);
uint32_t kl_local_save(uint64_t host, uint64_t context, KlLocalScope vault, KlLocalScope recovery);
#endif
/* Optional post-save platform metadata, exact Rust-owned lifecycle authority.
 * Checks token/writer/authority/source epoch and Clean/no-attempt with both
 * revision and saved_revision equal to expected_revision. No IO or new writer.
 * publish calls a nonnull action once synchronously only after the exact check,
 * under Core's lifecycle fence. Action may only publish one sealed namespace
 * syscall via its native grant fence: no bulk IO/hash/KDF/wait/Core reentry.
 * Callback status is returned unchanged. Failure never calls the action. */
uint32_t kl_local_saved_location_check(uint64_t host, uint64_t writer,
 KlSessionToken token, uint64_t authority, uint64_t expected_revision);
uint32_t kl_local_saved_location_publish(uint64_t host, uint64_t writer,
 KlSessionToken token, uint64_t authority, uint64_t expected_revision,
 KlLocalAction action, void *action_context);
uint32_t kl_local_state(uint64_t host, uint64_t context, KlLocalState *out_state);
uint32_t kl_local_revoke(uint64_t host, uint64_t context, uint64_t authority);
/* close forgets revoked business attempts, not disk recovery obligations. Native
 * must lock/close the session separately and keep encrypted draft/file sidecars.
 */
uint32_t kl_local_close(uint64_t host, uint64_t context);
#ifdef KEEPLUNE_LEGACY_WRITE_HARNESS
/* Probe does not unlock. result:0 absent,1 unsaved,2 saved,3 different original.
 * Damaged envelope is14, not absence. Output zeroed on errors. Original input is
 * freshly obtained encrypted bytes, bounded32MiB. No plaintext is returned.
 */
uint32_t kl_local_recovery_probe(KlLocalScope recovery, const uint8_t *source_id32,
    const uint8_t *observed, size_t observed_len, uint32_t *out_disposition);
/* Additive local extension1 metadata: same disposition as probe; fingerprint is
 * SHA256 of the exact complete encrypted envelope, zero if absent/on error.
 * It is not authentication. Used by the historical saved-record harness.
 */
typedef struct { uint32_t disposition; uint32_t reserved; uint8_t fingerprint[32]; } KlLocalRecoveryInfo;
uint32_t kl_local_recovery_inspect(KlLocalScope recovery, const uint8_t *source_id32,
    const uint8_t *observed, size_t observed_len, KlLocalRecoveryInfo *out_info);
/* Historical saved-record harness only. Caller first revokes its editing
 * session and supplies the current original snapshot. Rust retires only the
 * exact envelope already reflected in those bytes. No original-file writes. */
uint32_t kl_local_recovery_retire_saved(KlLocalScope recovery, const uint8_t *source_id32,
    const uint8_t *expected_fingerprint32, const uint8_t *observed, size_t observed_len);
#endif
/* Owned private recovery read capability, version1/reserved0. with_scope
 * borrows one private directory scope, synchronously exactly once on the calling
 * thread; never retain action/context. retain/release are thread-safe. Register
 * captures the exact HostRegistry/source epoch/generation, snapshot required and
 * no pending read. One registration per host, replacement revokes the former.
 * Query never initializes/settles a transaction, retires a draft or writes the
 * original. Lock/shutdown/source changes revoke results; release outside locks. */
typedef uint32_t (*KlRecoveryReadScopeAction)(void *, KlLocalScope);
typedef struct {
 uint32_t abi_version; uint32_t reserved; void *context;
 void (*retain)(void *); void (*release)(void *);
 uint32_t (*with_scope)(void *, KlRecoveryReadScopeAction, void *);
} KlRecoveryReadScopePort;
uint32_t kl_recovery_read_scope_register(uint64_t host, uint64_t source,
 const uint8_t *source_id32, KlRecoveryReadScopePort port, uint64_t *out_registration);
uint32_t kl_recovery_read_scope_unregister(uint64_t host, uint64_t registration);
/* Owned synchronous scoped recovery provider. ABI version 1; reserved zero.
 * retain/release thread-safe. with_scopes calls action exactly once synchronously
 * on its calling thread while both leases remain valid, propagates its status,
 * never stores action/context, and fails if directory selection changes.
 * Registration is source/epoch/host-generation bound. unregister revokes inflight
 * results; lock/shutdown also revoke. Unconfirmed typed editing authorization
 * is owned by this registration: unregister/drop abandons its exact authority;
 * confirm transfers ownership after platform observer adoption. Existing dirty
 * candidates are retained. No passwords cross this capability ABI. */
typedef uint32_t (*KlRestoreScopeAction)(void *, KlLocalScope, KlLocalScope);
typedef struct {
    uint32_t abi_version; uint32_t reserved; void *context;
    void (*retain)(void *); void (*release)(void *);
    uint32_t (*with_scopes)(void *, KlRestoreScopeAction, void *);
} KlRestoreScopePort;
uint32_t kl_restore_scope_register(uint64_t host, uint64_t source,
    const uint8_t *id32, const uint8_t *name, size_t name_len,
    KlRestoreScopePort port, uint64_t *out_registration);
/* Provisional writer adoption is Rust-owned. check validates an exact pending
 * typed authorization before native observer installation. Typed confirm moves
 * it to a confirmed provisional receipt; claim validates and consumes that
 * receipt exactly once before native ownership is accepted. Unregister/lock
 * revokes both unclaimed phases, preserving advanced/dirty models and recovery.
 * Neither call borrows file descriptors or creates another writer. */
uint32_t kl_restore_scope_editing_check(uint64_t host, uint64_t source,
 uint64_t registration, KlSessionToken token, uint64_t writer, uint64_t authority);
uint32_t kl_restore_scope_editing_claim(uint64_t host, uint64_t source,
 uint64_t registration, KlSessionToken token, uint64_t writer, uint64_t authority);
/* A successful typed restore remains owned by its scope until this exact
 * receipt is claimed after native observer installation. Closing the scope
 * reclaims an unclaimed token/writer even when the FRB reply was lost; it never
 * archives/deletes the encrypted recovery record. Claim is one-shot and checks
 * live source/generation/authority/revision. No mutex is held through KDF. */
/* Check the live pending receipt before installing native observers. This does not claim it. */
uint32_t kl_restore_scope_unlock_check(uint64_t host, uint64_t source,
    uint64_t registration, KlSessionToken token, uint64_t writer, uint64_t authority);
uint32_t kl_restore_scope_unlock_claim(uint64_t host, uint64_t source,
 uint64_t registration, KlSessionToken token, uint64_t writer, uint64_t authority);
uint32_t kl_restore_scope_unregister(uint64_t host, uint64_t registration);

#ifdef KEEPLUNE_LEGACY_WRITE_HARNESS
uint32_t kl_local_restore(uint64_t host, uint64_t source, KlLocalScope vault,
    KlLocalScope recovery, const uint8_t *name, size_t name_len, const uint8_t *source_id32,
    const uint8_t *password, size_t password_len, const uint8_t *keyfile, size_t keyfile_len,
    uint32_t flags, KlSessionToken *out_token, uint64_t *out_context, uint64_t *out_authority);
/* User-directed reconciliation only. Fresh grant; unknown external data never
 * overwritten. A clean journal alone is not proof of a successful original save.
 */
uint32_t kl_local_reconcile(uint64_t host, uint64_t context, KlLocalScope vault);
uint32_t kl_local_reauthorize(uint64_t host, uint64_t context, KlLocalScope vault, uint64_t *out_authority);
uint32_t kl_local_file_recover(KlLocalScope vault, const uint8_t *name, size_t name_len);
uint32_t kl_local_draft_recover(KlLocalScope recovery, const uint8_t *source_id32);
#endif

/* Additive ABI6 paged group metadata and direct-group entry list, limit1..100.
 * Group JSON includes has_children (boolean) for paged tree disclosure.
 * Same bounded JSON/zero-length/epoch/revision contracts as entries_page;
 * status mapping and token revocation are unchanged.
 */
uint32_t kl_groups_page(uint64_t host, KlSessionToken token, uint64_t offset, uint32_t limit,
    uint8_t *buffer, size_t capacity, size_t *out_len);
uint32_t kl_group_entries_page(uint64_t host, KlSessionToken token, const uint8_t *group, size_t group_len,
    uint64_t offset, uint32_t limit, uint8_t *buffer, size_t capacity, size_t *out_len);
#ifdef KEEPLUNE_LEGACY_WRITE_HARNESS
/* Local ABI2 mutation JSON, <=5MiB, unknown keys rejected:
 * {kind:create_group,parent:null|uuid,name:string}, {kind:rename_group,id:uuid,name:string},
 * {kind:create_entry,group:null|uuid,fields:[same bounded fields as local_edit]},
 * {kind:move_entry,id:uuid,group:uuid}, {kind:move_group,id:uuid,parent:uuid}.
 * {kind:batch,operations:[trash_entry|trash_group|restore_entry|restore_group|delete_entry|delete_group|move_entry|move_group|add_tags|remove_tags|copy_entry]},
 *   1..100 unique existing entries/groups, no nesting; add_tags keeps existing tags and appends history;
 *   copy_entry creates a new UUID in the source group with current content and no old history;
 *   one cloned staged edit and one save.
 * {kind:trash_entry|trash_group|restore_entry|restore_group|delete_entry|delete_group,id:uuid},
 * {kind:restore_history,id:uuid,index:u64,revision:u64} requires exact revision;
 * restores complete contents, keeps location and appends former current history.
 * {kind:remove_field,id:uuid,name:string,revision:u64} requires exact revision;
 * custom text fields only, name1..4096 UTF8 bytes, not recycled entries.
 * Title/UserName/Password/URL/Notes cannot be removed. The former current entry
 * is appended to history before removal; other fields/protection/binaries remain.
 * {kind:empty_recycle_bin}. Permanent deletion only accepts recycled objects;
 * root and recycle container cannot be deleted. Restoration uses a live original
 * parent outside the bin or root. Group/detail projections include recycle state;
 * search excludes recycled descendants (including empty-query active listing).
 * Root/cyclic moves and unchanged parent are rejected; identity, history and
 * protected fields are retained; previous parent and location time are updated.
 * No plaintext output. Acceptance already durably preserves encrypted recovery;
 * lock/revoke/shutdown and concurrent revision changes reject late publication.
 */
/* Change credentials as a recoverable unsaved modification, exact revision.
 * flags1=password (including explicit empty),2=keyfile,3=both; zero refused.
 * Accepted draft and further saves use NEW credentials; original remains OLD
 * until explicit save. Restore unsaved recovery with NEW credentials directly.
 * Lock/close/revoke reject publication and no old key may encode new revisions.
 */
uint32_t kl_local_change_credentials(uint64_t host, uint64_t local, KlLocalScope recovery,
    uint64_t revision, const uint8_t *password, size_t password_len,
    const uint8_t *keyfile, size_t keyfile_len, uint32_t flags);
/* Borrowed data must fit the codec image envelope (currently 32MiB), with
 * aggregate payload/model/work admission; UTF8 basename<=255. Duplicate name is CONFLICT.
 * Accepted add/remove append full former-current history and persist recovery.
 * Remove uses local_mutate {kind:remove_attachment,id,name,revision}.
 */
uint32_t kl_local_attachment_add(uint64_t host, uint64_t local, KlLocalScope recovery,
    const uint8_t *id, size_t id_len, const uint8_t *name, size_t name_len,
    const uint8_t *data, size_t data_len, uint64_t revision);
#endif
/* Explicit plaintext export, creates a new 0600 file; existing files never replaced.
 * Borrowed scope until return. Core->Native fence seals final publication; no bytes
 * cross UI transport. Error15 means target may exist: inspect before retry.
 * Pending plaintext file may survive abrupt process exit in user-chosen directory.
 */
/* Owned output capability, ABI version1/reserved0. Synchronous same-thread
 * with_scope calls action exactly once, holds grant/coordination for its entire
 * call, never retains action/context. retain/release thread-safe. No file bytes
 * cross this capability ABI. Basename<=255 UTF8 bytes, no path/control chars.
 * One registration per host; replacement/lock/close/shutdown revokes old scope.
 * First legitimate typed dispatch binds the capability exclusively, even on
 * failure. Attachment export is single-use.
 * Post-publication accessor failure is uncertain, never confirmed success.
 * unregister is owner-exact. Release is never invoked under registry locks. */
typedef uint32_t (*KlOutputScopeAction)(void *, KlLocalScope);
typedef struct {
 uint32_t abi_version; uint32_t reserved; void *context;
 void (*retain)(void *); void (*release)(void *);
 uint32_t (*with_scope)(void *, KlOutputScopeAction, void *);
} KlOutputScopePort;
uint32_t kl_output_scope_register(uint64_t host, KlSessionToken token,
 const uint8_t *basename, size_t basename_len, KlOutputScopePort port,
 uint64_t *out_registration);
/* New-vault candidates remain in Rust; initial request=0 captures generation.
 * Rebinding a nonzero request keeps name and sealed directory identity. Last
 * scope unregister cancels candidate; register replacement before closing old. */
uint32_t kl_creation_scope_register(uint64_t host, uint64_t request,
 const uint8_t *name, size_t name_len, KlOutputScopePort port, uint64_t *out_registration);
uint32_t kl_creation_scope_unregister(uint64_t host, uint64_t registration);
uint32_t kl_creation_scope_created(uint64_t host, uint64_t request,
 uint64_t registration, uint8_t *out_created);
uint32_t kl_output_scope_unregister(uint64_t host, uint64_t registration);
#ifdef KEEPLUNE_LEGACY_WRITE_HARNESS
uint32_t kl_attachment_export(uint64_t host, KlSessionToken token,
    const uint8_t *id, size_t id_len, const uint8_t *name, size_t name_len, uint64_t revision,
    KlLocalScope destination, const uint8_t *filename, size_t filename_len);
/* Additive JSON kind edit_metadata: required revision; optional name,
 * history_max_items/history_max_size (signed i64, -1 unlimited, null/absent unchanged),
 * confirm_history_pruning (default false). Any history-limit request requires true.
 * recycle_bin_enabled (boolean; null/absent unchanged) edits only the native policy
 * and timestamps; never creates/deletes a group or deletes existing recycle content.
 * Trash while explicitly disabled is INVALID_ARGUMENT, never implicit enable/delete.
 * Explicit delete_entry/delete_group may permanently remove active content only
 * while recycle_bin_enabled is false; otherwise they require recycled content.
 * Caller must separately confirm irreversible deletion and complete its high-risk
 * backup before mutation. Root, recycle-container and its ancestors cannot be deleted.
 * Existing qualified context only; same recovery durability, error mapping and
 * epoch/generation revocation contract. Old revision => CONFLICT. No batch support.
 * Caller must obtain explicit pruning confirmation and high-risk snapshot before
 * history changes, then use ordinary safe save; accepted staging does not save KDBX.
 */
uint32_t kl_local_mutate(uint64_t host, uint64_t context, KlLocalScope recovery, const uint8_t *json, size_t json_len);
#endif

#ifdef KEEPLUNE_LEGACY_WRITE_HARNESS
/* Local ABI2 new KDBX4.1 vault. Begin BEFORE async dispatch captures generation
 * and a one-use cancellation ticket; max64 pending requests. No secrets retained
 * by a request. Out request is zero on errors. Credentials never configure KDF:
 * production Argon2id v1.3,64MiB,3 passes,2 lanes; AES256/GZip/ChaCha20 inner.
 * create uses authorized create-no-replace + complete encrypted verification.
 * It does not publish a session; open the resulting file through normal source
 * authorization.15 means a file may exist; explicitly recover/check, don't retry
 * overwrite. cancel/close do not wait for KDF or bulk IO; namespace publication
 * and late completion respect their cancellation and host lock/shutdown.
 */
uint32_t kl_local_new_begin(uint64_t host, uint64_t *out_request);
uint32_t kl_local_new_create(uint64_t host, uint64_t request, KlLocalScope destination,
    const uint8_t *name, size_t name_len, const uint8_t *title, size_t title_len,
    const uint8_t *password, size_t password_len, const uint8_t *keyfile, size_t keyfile_len, uint32_t flags);
uint32_t kl_local_new_cancel(uint64_t host, uint64_t request);
uint32_t kl_local_new_close(uint64_t host, uint64_t request);
#endif

/* Trusted platform-only protected store, callback version 1. Never pass through
 * Dart/FRB DTOs. context is non-NULL and thread-safe; all callbacks are required.
 * Register copies this table and takes one context retain; unregister/host destroy
 * releases it after in-flight operations and owned cleanup no longer reference it.
 * source must belong to host. Duplicate registration is refused, never replaced.
 * operation_create returns a retained isolated cancellation capability. cancel may
 * race synchronous add/read; operation_release waits until its Rust owner is gone.
 * locator=64 and ownership=32 public bytes, payload=144 protected bytes exactly.
 * read calls visitor synchronously once on its calling thread, before returning;
 * no pointer may escape a callback. Raw OSStatus: 0 success, -128 cancel,
 * -25299 duplicate, -25300 not found; other statuses fail closed.
 * delete_owned uses one atomic locator+ownership conditional OS delete, and a fresh
 * noninteractive context independent of any canceled interactive operation.
 * No callback may unwind, reenter Core during publication, or retain secret bytes.
 * A late callback cannot authorize publication: Core source/config and operation
 * cancellation fences remain mandatory. Cancel is not proof an add never happened.
 */
typedef void (*KlQuickBorrowVisitor)(void *, const uint8_t *, uint64_t);
typedef struct {
    uint32_t version, reserved;
    void *context;
    void (*retain)(void *);
    void (*release)(void *);
    void *(*operation_create)(void *);
    void (*operation_cancel)(void *, void *);
    void (*operation_release)(void *, void *);
    int32_t (*add)(void *, void *, const uint8_t *, uint64_t, const uint8_t *, uint64_t, const uint8_t *, uint64_t);
    int32_t (*read)(void *, void *, const uint8_t *, uint64_t, const uint8_t *, uint64_t, void *, KlQuickBorrowVisitor);
    int32_t (*delete_owned)(void *, const uint8_t *, uint64_t, const uint8_t *, uint64_t);
} KlProtectedKeychainCallbacks;
/* Local-product only: stable points to exactly 32 nonsecret source identity
 * bytes; both descriptors are borrowed private 0700 app-container directories.
 * Rust duplicates them and owns durable metadata; this must precede unlock.
 * Failure never grants configured status or permission to overwrite a vault. */
uint32_t kl_quick_source_attach(uint64_t host, uint64_t source, const uint8_t *stable,
    int32_t journal_fd, int32_t configuration_fd);
/* Same descriptor and callback contracts. If attachment fails, Rust retires
 * only the callback registration created by this operation. */
uint32_t kl_quick_source_bind_platform(uint64_t host, uint64_t source, const uint8_t *stable,
    int32_t journal_fd, int32_t configuration_fd, const KlProtectedKeychainCallbacks *callbacks);
uint32_t kl_quick_platform_register(uint64_t host, uint64_t source, const KlProtectedKeychainCallbacks *callbacks);
/* Cancel/unregister are idempotent exact-scope cleanup, including stale owners. */
uint32_t kl_quick_platform_unregister(uint64_t host, uint64_t source);
uint32_t kl_quick_platform_cancel(uint64_t host, uint64_t source);

#ifdef __cplusplus
}
#endif
#endif

