#ifndef KEEPLUNE_H
#define KEEPLUNE_H
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/* Foundation ABI v27. Not yet a stable public SDK. Earlier entrypoints remain available.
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
    KL_BACKUP_FAILED = 16,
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
uint32_t kl_host_create(uint64_t *out_host);
uint32_t kl_host_destroy(uint64_t host);
uint32_t kl_host_lock_all(uint64_t host);
/* Lock every session but retain source handles and bounded ciphertext so the
 * same selected file can be unlocked again. Read bindings/bookmarks stay valid.
 * Use kl_host_lock_all for a full close that also removes sources. */
/* Read-only lifecycle snapshot for the typed FRB bridge; same JSON contract as
 * the Swift snapshot channel, bounded output. */
uint32_t kl_host_snapshot(uint64_t host, uint8_t *buffer, size_t capacity, size_t *out_len);
uint32_t kl_host_lock_sessions(uint64_t host);
/* Private automatic-backup directory. root/vault_id are bounded UTF-8 strings;
 * root must already resolve to a private 0700 directory or be creatable by the
 * caller. kl_backup_due writes 1 when today's UTC automatic/high-risk snapshot is
 * missing (a read-only observation, not authority to skip a later create).
 * kl_backup_create now ENSURES the daily point: high_risk=0 returns an existing
 * same-UTC-day Automatic/HighRisk canonical name after checking that snapshot is
 * a regular nonempty bounded file; it does not overwrite bytes/index or rotate.
 * If none exists, it creates and durably indexes one. high_risk=1 ALWAYS creates
 * a fresh point. Caller supplies current encrypted bytes and requested kind;
 * Rust decides daily due/create. Manual backups remain outside this store.
 * Both create APIs serialize index check/create/rotation in this process by
 * directory (dev,inode)+vault ID. This is NOT a cross-process lock or protection
 * against uncooperative external writers. Caller still holds the native grant.
 * payload <=32 MiB and nonempty even on reuse. Require writable non-null output
 * buffer>=256 and out_len before ANY IO; no mutating capacity probe. out_len=0
 * on failure. Existing force-create Storage primitive is unchanged. Corrupt index is INVALID_DATABASE,
 * not silently recreated. Index/temporary files are isolated by vault_id. Legacy
 * index.json is imported only for its owning vault and is left unchanged; named
 * read/verify/restore requests reject another vault's canonical filename. Current
 * limit applies at the next successful snapshot, not while browsing. These
 * functions do not retain a handle or credentials. */
uint32_t kl_backup_due(const uint8_t *root, size_t root_len,
    const uint8_t *vault_id, size_t vault_id_len, uint32_t limit, uint64_t now,
    uint32_t *out_due);
uint32_t kl_backup_verify(const uint8_t *root, size_t root_len,
    const uint8_t *vault_id, size_t vault_id_len, uint32_t limit,
    const uint8_t *name, size_t name_len, const uint8_t *password,
    size_t password_len, uint8_t *buffer, size_t capacity, size_t *out_len);
uint32_t kl_backup_list(const uint8_t *root, size_t root_len,
    const uint8_t *vault_id, size_t vault_id_len, uint32_t limit,
    uint8_t *buffer, size_t capacity, size_t *out_len);
uint32_t kl_backup_create(const uint8_t *root, size_t root_len,
    const uint8_t *vault_id, size_t vault_id_len, uint32_t limit, uint64_t now,
    uint32_t high_risk, const uint8_t *payload, size_t payload_len,
    uint8_t *buffer, size_t capacity, size_t *out_len);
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
 * Tickets are single-use; a newer begin supersedes the older read. Cancel on I/O
 * failure. Unlock while a read is pending returns CONFLICT; unpopulated is NOT_FOUND.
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
/* Same JSON/output contract as kl_entries_page, filtered by direct or inherited
 * group tag (exact UTF-8, <=128 bytes). */
uint32_t kl_entries_by_tag(uint64_t host, KlSessionToken token,
                           const uint8_t *tag, size_t tag_len, uint64_t offset, uint32_t limit,
                           uint8_t *buffer, size_t capacity, size_t *out_len);

/* Optional formal local-product extension, ABI1. Main ABI is v13; this extension layout remains ABI1.
 * kl_local_abi_version is always present: 0 means extension NOT LINKED; other
 * kl_local_* functions exist only with local-product. Never link a calling target
 * to a default reader archive. There are no fixture/stage/debug callbacks here.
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
typedef struct { int32_t descriptor; uint32_t reserved; KlLocalCallbacks callbacks; } KlLocalScope;
/* Owned read-only backup directory provider, independent of writer grants.
 * with_scope invokes action exactly once synchronously on the same thread.
 * Borrowed descriptors/callbacks cannot escape; retain/release are thread safe.
 * Capture the selected-directory generation in the provider: never silently use
 * a newer selection. Nonzero outer result cancels even an inner success. */
typedef uint32_t (*KlBackupReadAction)(void *action_context, KlLocalScope backup);
typedef struct {
    uint32_t abi_version; uint32_t reserved; void *context;
    void (*retain)(void *context); void (*release)(void *context);
    uint32_t (*with_scope)(void *context, KlBackupReadAction action, void *action_context);
} KlBackupReadScopePort;
typedef struct { uint64_t registration; uint64_t source_epoch; } KlBackupReadIdentity;
/* 0/0 optional_session permits locked selected-source browsing. Otherwise both
 * values must be nonzero and identify a live session belonging to this source.
 * source_id32 is the current Native source identity, not supplied by Dart.
 * At most one registration per host; a new registration revokes its predecessor.
 * Output is zeroed on failure. Closing/locking/changing source revokes work. */
uint32_t kl_backup_read_scope_register(uint64_t host, uint64_t source,
    KlSessionToken optional_session, const uint8_t *source_id32,
    KlBackupReadScopePort port, KlBackupReadIdentity *out);
uint32_t kl_backup_read_scope_unregister(uint64_t host, uint64_t registration);
/* Verified restoration: name/vault identity/SHA come exclusively from the
 * registration+verified token. expected_revision is the confirmation's witness.
 * Actual encrypted bytes are checked against that SHA before authentication or
 * publication; all three scopes retain directory-generation checks. */
uint32_t kl_local_restore_backup_verified(uint64_t host, uint64_t writer,
    KlLocalScope vault, KlLocalScope backups, KlLocalScope recovery,
    uint64_t registration, uint64_t verified_token, uint64_t expected_revision,
    uint32_t limit, const uint8_t *password, size_t password_len);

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
uint32_t kl_local_discard_staged_attachment(uint64_t host,uint64_t writer,uint64_t session,
    uint64_t epoch,uint64_t registration,const uint8_t *token,size_t token_len);
uint32_t kl_local_discard_all_staged_attachments(uint64_t host,uint64_t writer,
    uint64_t session,uint64_t epoch,uint64_t registration);

/* Additive scoped automatic-backup operations, local-product only. Same live
 * borrowed scope/callback/namespace-fence and no-retention contract as local IO.
 * FD is not authority. Native supplies the user-selected write grant throughout
 * each synchronous call and rejects stale late results using its generation.
 * No paths or directories are created/resolved, no FD is duplicated/retained.
 * due/list/verify share the private backup value/JSON limits; names are vault-
 * bound. create has the same Rust daily ensure/fresh high-risk semantics as the
 * private create above; a returned daily name can identify a pre-existing point
 * whose bytes differ from today's newly supplied payload. It REQUIRES >=256
 * output capacity before any IO, no mutating probe.
 * If clock rollback plus retention cannot keep a new daily point without
 * discarding a required HighRisk protection point, RESOURCE_LIMIT is returned
 * before snapshot/index publication; no protection point is silently removed.
 * Existing private path APIs remain for private container compatibility only.
 * Scope refusal maps to STALE_EPOCH, IO to STORAGE_UNAVAILABLE, corrupt index to
 * INVALID_DATABASE; index publication/sync uncertainty remains COMMIT_UNCERTAIN
 * even when authority is subsequently revoked. No original vault write/restore
 * is exposed by these calls. Snapshot creation requires retention 1..100.
 * Callers must not blindly retry uncertain IO: a valid encrypted orphan may be
 * left before index publication; inspect the fresh index before another create.
 */
uint32_t kl_backup_scope_due(KlLocalScope directory, const uint8_t *vault_id,
    size_t vault_id_len, uint32_t limit, uint64_t now, uint32_t *out_due);
uint32_t kl_backup_scope_list(KlLocalScope directory, const uint8_t *vault_id,
    size_t vault_id_len, uint32_t limit, uint8_t *buffer, size_t capacity, size_t *out_len);
uint32_t kl_backup_scope_create(KlLocalScope directory, const uint8_t *vault_id,
    size_t vault_id_len, uint32_t limit, uint64_t now, uint32_t high_risk,
    const uint8_t *payload, size_t payload_len, uint8_t *buffer, size_t capacity, size_t *out_len);
uint32_t kl_backup_scope_verify(KlLocalScope directory, const uint8_t *vault_id,
    size_t vault_id_len, uint32_t limit, const uint8_t *name, size_t name_len,
    const uint8_t *password, size_t password_len, uint8_t *buffer, size_t capacity, size_t *out_len);

/* Legacy two-directory ABI: returns RECOVERY_REQUIRED without filesystem IO.
 * It cannot inspect/retire persisted drafts. Use the additive three-directory
 * API below. Existing symbols, local ABI1 and these layouts stay stable; main ABI is now 13. */
uint32_t kl_local_restore_backup_scope(uint64_t host, uint64_t context,
    KlLocalScope vault, KlLocalScope backups, const uint8_t *vault_id,
    size_t vault_id_len, uint32_t limit, const uint8_t *name, size_t name_len,
    const uint8_t *password, size_t password_len);
/* Explicit authenticated backup replacement. Borrow original, backup and bound
 * recovery-directory scopes for this synchronous call; retain/duplicate no FD.
 * Core exclusively reserves a clean saved binding, capturing token, generation,
 * source epoch, authority, revision and attempt. Edits/concurrent saves refuse.
 * KDF/IO runs outside Core's mutex; namespace publication rechecks Core->Native.
 * Lock/shutdown/revoke/reauthorize/source refresh retire the ticket. A retired
 * worker cannot close a later session. External original changes conflict.
 * Only an exact AlreadySaved envelope matching the observed original is archived
 * before replacement. Unknown/Unsaved drafts refuse restoration. Archives remain
 * encrypted. A failed replacement retains original and protection point, with
 * the Core marker cleared only for the exact archived saved candidate.
 * Selected backup stays pinned until successful replacement, including limit1;
 * limit0 refuses. Successful replacement rotates then closes old Core sessions.
 * COMMIT_UNCERTAIN dominates failures after possible publication; Native outer
 * scope failure after success must preserve it. No write eligibility added. */
uint32_t kl_local_restore_backup_recovery(uint64_t host, uint64_t context,
    KlLocalScope vault, KlLocalScope backups, KlLocalScope recovery,
    const uint8_t *vault_id, size_t vault_id_len, uint32_t limit,
    const uint8_t *name, size_t name_len, const uint8_t *password, size_t password_len);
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
/* phase:0 clean,1 dirty,2 encoding,3 prepared,4 saving,5 conflict,
 * 6 recovery_required,7 uncertain,8 reopen_required. Never display codes in UI.
 * State is metadata only; authority is the observer's exact revocation cookie.
 */
typedef struct { uint32_t phase; uint32_t reserved; uint64_t revision;
    uint64_t saved_revision; uint64_t authority; } KlLocalState;
uint32_t kl_local_source_unlock(uint64_t host, uint64_t source,
    const uint8_t *password, size_t password_len, const uint8_t *keyfile,
    size_t keyfile_len, uint32_t flags, KlSessionToken *out_token);
/* Fresh scoped directory read must equal the formal unlocked session's source.
 * Registers a Core binding, no file modification. out_context/authority zeroed.
 */
uint32_t kl_local_bind(uint64_t host, KlSessionToken token, KlLocalScope vault,
    KlLocalScope recovery, const uint8_t *name, size_t name_len,
    const uint8_t *source_id32, uint64_t *out_context, uint64_t *out_authority);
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
/* Legacy path ABI returns RECOVERY_REQUIRED without filesystem IO. Use
 * kl_local_restore_backup_recovery with the Native recovery grant.
 * Historical contract: restore a verified automatic backup. A high-risk
 * pre-restore snapshot of the current file is written first; the replacement
 * uses the authorized directory provider with the observed current version, so
 * an external change between observation and commit is CONFLICT. The backup is
 * unlocked with the supplied password before any write. On success all sessions
 * and sources are locked; Native must close/reset its selection. No bytes,
 * credentials or paths are returned. */
uint32_t kl_local_restore_backup(uint64_t host, uint64_t context, KlLocalScope vault,
    const uint8_t *root, size_t root_len, const uint8_t *vault_id, size_t vault_id_len,
    uint32_t limit, const uint8_t *name, size_t name_len,
    const uint8_t *password, size_t password_len);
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
/* Probe does not unlock. result:0 absent,1 unsaved,2 saved,3 different original.
 * Damaged envelope is14, not absence. Output zeroed on errors. Original input is
 * freshly obtained encrypted bytes, bounded32MiB. No plaintext is returned.
 */
uint32_t kl_local_recovery_probe(KlLocalScope recovery, const uint8_t *source_id32,
    const uint8_t *observed, size_t observed_len, uint32_t *out_disposition);
/* Additive local extension1 metadata: same disposition as probe; fingerprint is
 * SHA256 of the exact complete encrypted envelope, zero if absent/on error.
 * It is not authentication. It must accompany a user's explicit discard choice.
 */
typedef struct { uint32_t disposition; uint32_t reserved; uint8_t fingerprint[32]; } KlLocalRecoveryInfo;
/* Exact private draft observation for an explicit retirement confirmation.
 * No original-file IO or disposition inference; metadata only. Writes32 zero
 * bytes on failure; NOT_FOUND if no active draft. Does not authorize retirement
 * without the existing revoke-first and exact fingerprint contract. */
uint32_t kl_local_recovery_observe(KlLocalScope recovery, const uint8_t *source_id32,
    uint8_t *out_fingerprint32);
uint32_t kl_local_recovery_inspect(KlLocalScope recovery, const uint8_t *source_id32,
    const uint8_t *observed, size_t observed_len, KlLocalRecoveryInfo *out_info);
/* Caller first locks/revokes its editing session. Retire ONLY the exact observed
 * envelope into a durable encrypted archive, never overwrite a newer draft or
 * original vault. No permanent deletion/purge. Pending journal/damage refused.
 * Retry of the same retired fingerprint succeeds while the matching archive is
 * intact and no newer active draft exists.15 means removal/sync may have occurred;
 * inspect actual state before another action. Archives require later retention UI.
 */
uint32_t kl_local_recovery_retire(KlLocalScope recovery, const uint8_t *source_id32,
    const uint8_t *expected_fingerprint32);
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
/* Platform enumerates only bounded opaque locators/display names. Rust copies
 * <=20 entries; names 1..255 UTF8 bytes, no path/control; IDs nonzero and unique.
 * offset<=8192; next_offset=UINT64_MAX means no next page, otherwise offset+count
 * <=8192. Empty pages cannot have next. No JSON, bookmarks or paths are retained.
 * Read provider ABI1 ownership/exact-once/same-thread lease contract applies.
 * One page per host, <=16 hosts; replacement/unregister/lock/shutdown revoke.
 * Query never unlocks, settles transactions, retires drafts or reads plaintext.
 * Missing envelopes are skipped; invalid envelopes are unavailable entries.
 * Result remains bound to original generation and source-epoch topology.
 */
typedef struct { uint8_t source_id[32]; const uint8_t *name; size_t name_len; } KlRecoveryCatalogCandidate;
uint32_t kl_recovery_catalog_scope_register(uint64_t host,
 const KlRecoveryCatalogCandidate *candidates, size_t count, uint64_t offset,
 uint64_t next_offset, KlRecoveryReadScopePort port, uint64_t *out_registration);
uint32_t kl_recovery_catalog_scope_unregister(uint64_t host, uint64_t registration);
/* Only after successful query: <=20 opaque IDs, packed32 bytes each. capacity is
 * count of IDs, all output bytes/count zeroed on failure when pointers valid.
 * Pending-only identity comes from Rust envelope validation, not Native parsing.
 * offset0 may insert it and consume19/20 locators; later pages suppress it. */
uint32_t kl_recovery_catalog_selection_ids(uint64_t host, uint64_t registration,
 uint8_t *out_ids, size_t capacity, uint32_t *out_count);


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
uint32_t kl_restore_scope_unlock_claim(uint64_t host, uint64_t source,
 uint64_t registration, KlSessionToken token, uint64_t writer, uint64_t authority);
uint32_t kl_restore_scope_unregister(uint64_t host, uint64_t registration);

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

/* Additive ABI6 paged group metadata and direct-group entry list, limit1..100.
 * Group JSON includes has_children (boolean) for paged tree disclosure.
 * Same bounded JSON/zero-length/epoch/revision contracts as entries_page;
 * status mapping and token revocation are unchanged.
 */
uint32_t kl_groups_page(uint64_t host, KlSessionToken token, uint64_t offset, uint32_t limit,
    uint8_t *buffer, size_t capacity, size_t *out_len);
uint32_t kl_group_entries_page(uint64_t host, KlSessionToken token, const uint8_t *group, size_t group_len,
    uint64_t offset, uint32_t limit, uint8_t *buffer, size_t capacity, size_t *out_len);
/* Local ABI1 mutation JSON, <=5MiB, unknown keys rejected:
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
/* Ordinary4.1 Save As from the current qualified session; exact revision.
 * No credentials or encrypted bytes cross the bridge; existing targets never
 * replaced. Cancel/close this request preserves the current library session.
 * state0=prepared,1=creating,2=reconciling,3=needs-check,4=created. An accessor
 * failure, even after inner success, must call scope_failed; explicitly reconcile
 * the same destination before retry. Lock/close/source or revision changes revoke
 * all namespace publication. out handle/phase are zeroed on error.
 */
uint32_t kl_save_as_prepare(uint64_t host, KlSessionToken token, uint64_t revision,
    KlLocalScope destination, const uint8_t *name, size_t name_len, uint64_t *out);
/* Explicit manual backup, same output/scope contract and lifecycle as Save As.
 * Core requires the observed session to remain clean through encoding, every
 * publication fence and finish (including same-revision uncertainty/recovery).
 * Ordinary save_as_prepare retains its dirty-copy behavior. A finished manual
 * backup leaves the current session open and does not archive recovery state. */
uint32_t kl_manual_backup_prepare(uint64_t host, KlSessionToken token, uint64_t revision,
    KlLocalScope destination, const uint8_t *name, size_t name_len, uint64_t *out);
/* Fresh-authenticated encrypted recovery copy, even if original has changed.
 * No editing token or original write authority is created. Source epoch/global
 * generation revoke authentication and creation. Exact private fingerprint is
 * required; output handle is zeroed on failure. No destination/file IO yet. */
uint32_t kl_save_as_prepare_recovery(uint64_t host, uint64_t source, KlLocalScope recovery,
    const uint8_t *source_id32, const uint8_t *fingerprint32,
    const uint8_t *password, size_t password_len, const uint8_t *keyfile, size_t keyfile_len,
    uint32_t flags, uint64_t *out);
/* Bind one new destination after authentication, before create. No file
 * mutation. Cancel request on complete accessor failure; do not reuse it. */
/* Fresh-authenticated private recovery when the original cannot be opened.
 * Requires no live source/session in this host. Reads no original and grants
 * no overwrite/session authority. Exact draft fingerprint, empty-on-failure,
 * bounded authentication and lock/shutdown/cancel contracts remain unchanged. */
uint32_t kl_save_as_prepare_detached_recovery(uint64_t host, KlLocalScope recovery,
    const uint8_t *source_id32, const uint8_t *expected_fingerprint32,
    const uint8_t *password, size_t password_len, const uint8_t *keyfile, size_t keyfile_len,
    uint32_t credential_flags, uint64_t *out_request);
uint32_t kl_save_as_set_destination(uint64_t host, uint64_t request, KlLocalScope destination,
    const uint8_t *name, size_t name_len);
uint32_t kl_save_as_create(uint64_t host, uint64_t request, KlLocalScope destination);
uint32_t kl_save_as_reconcile(uint64_t host, uint64_t request, KlLocalScope destination);
/* Progress remains observable after lock; this does not authorize candidate
 * access or namespace publication. Invalid requests clear out. */
uint32_t kl_save_as_state(uint64_t host, uint64_t request, uint32_t *out);
uint32_t kl_save_as_scope_failed(uint64_t host, uint64_t request);
/* After verified creation only: atomically close old editing session, then
 * archive only its exact accepted draft. Does not save/change the original.
 * Retry same request/private recovery scope on uncertain accessor completion;
 * newer/different drafts are retained and refused. No output or credentials. */
uint32_t kl_save_as_finish(uint64_t host, uint64_t request, KlLocalScope recovery);
/* Closing an ordinary session-copy releases its exact native request even
 * after lock revoked the Core plan. A different owner cannot close it. */
uint32_t kl_save_as_close(uint64_t host, uint64_t request);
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
 * failure. Attachment export is single-use. A manual-backup or ordinary-copy prepare retains its
 * exact pending SaveAsPlan until typed confirm transfers ownership to the caller;
 * unregister/replacement/drop cancels only unconfirmed plans. Confirmed plans
 * survive scope retirement and require explicit typed cancel (or owner C close).
 * Regrant may run only that plan at its pinned directory identity+basename;
 * reconcile and subsequent create are separate explicit user operations.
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
/* Recovery output is request-bound; source=0 means detached. Requires a typed
 * confirmed Recovery/DetachedRecovery request; never accepts Session/ManualBackup.
 * Same port ABI1/owned lease rules. First run pins destination directory+basename;
 * replacement scope cannot change target. No session token is synthesized.
 * Unregister revokes inflight IO, not the confirmed opaque request owner. */
uint32_t kl_recovery_copy_output_scope_register(uint64_t host, uint64_t source,
 uint64_t request, const uint8_t *basename, size_t basename_len,
 KlOutputScopePort port, uint64_t *out_registration);
/* New-vault candidates remain in Rust; initial request=0 captures generation.
 * Rebinding a nonzero request keeps name and sealed directory identity. Last
 * scope unregister cancels candidate; register replacement before closing old. */
uint32_t kl_creation_scope_register(uint64_t host, uint64_t request,
 const uint8_t *name, size_t name_len, KlOutputScopePort port, uint64_t *out_registration);
uint32_t kl_creation_scope_unregister(uint64_t host, uint64_t registration);
uint32_t kl_creation_scope_created(uint64_t host, uint64_t request,
 uint64_t registration, uint8_t *out_created);
uint32_t kl_output_scope_unregister(uint64_t host, uint64_t registration);
/* Owned private recovery-directory mutation capability. ABI1/reserved0, same
 * synchronous same-thread exactly-once action and retain/release contract as
 * OutputScopePort. Binds one exact ordinary session-copy request, not manual or
 * recovery-origin plans. No original-file writer needed. May survive successful
 * old-session closure for exact idempotent archival retry; host/source changes,
 * lock/shutdown, request close, unregister or replacement revoke it. One per host.
 * Rust alone checks completion proof/fingerprint and fences short namespace IO;
 * no plaintext/ciphertext crosses this provider. Outer failure after invoking
 * completion is uncertain. Provider release occurs outside global registries. */
typedef uint32_t (*KlRecoveryMutationScopeAction)(void *, KlLocalScope);
typedef struct {
 uint32_t abi_version; uint32_t reserved; void *context;
 void (*retain)(void *); void (*release)(void *);
 uint32_t (*with_scope)(void *, KlRecoveryMutationScopeAction, void *);
} KlRecoveryMutationScopePort;
uint32_t kl_recovery_mutation_scope_register(uint64_t host, uint64_t request,
 KlRecoveryMutationScopePort port, uint64_t *out_registration);
/* Explicit discard: source=0 only for a detached host. ID32 is platform locator
 * metadata; observation fingerprint and confirmation authority remain Rust-owned.
 * Unregister cancels all pending confirmations. Scope is synchronous ABI1. */
uint32_t kl_recovery_discard_scope_register(uint64_t host, uint64_t source,
 const uint8_t *source_id, KlRecoveryMutationScopePort port, uint64_t *out_registration);
uint32_t kl_recovery_discard_scope_unregister(uint64_t host, uint64_t registration);
uint32_t kl_recovery_discard_execution_revoked(uint64_t host, uint64_t ticket,
 uint64_t registration, uint8_t *out_revoked);
uint32_t kl_recovery_mutation_scope_unregister(uint64_t host, uint64_t registration);
/* Private recovery-copy authentication/transaction capability, ABI1/reserved0.
 * Same owned synchronous, same-thread exactly-once lease contract as above.
 * source0 explicitly means detached recovery and requires an empty host; otherwise
 * freeze this source epoch/host generation. ID/fingerprint are exact 32-byte
 * Rust-observed metadata cached by the platform, never supplied by Dart.
 * This capability may settle a private recovery transaction, so is not a read
 * scope. Rust wraps namespace actions in the matching Core lifecycle fence.
 * One registration per host. Unconfirmed typed prepare belongs to the scope:
 * retirement/replacement/drop cancels only that pending recovery-origin plan.
 * Native opaque adoption followed by typed confirm transfers plan ownership;
 * confirmed plan survives registration retirement until explicit owner close.
 * No credentials, model or candidate bytes cross this capability ABI. */
typedef uint32_t (*KlRecoveryCopyScopeAction)(void *, KlLocalScope);
typedef struct {
 uint32_t abi_version; uint32_t reserved; void *context;
 void (*retain)(void *); void (*release)(void *);
 uint32_t (*with_scope)(void *, KlRecoveryCopyScopeAction, void *);
} KlRecoveryCopyScopePort;
uint32_t kl_recovery_copy_scope_register(uint64_t host, uint64_t source,
 const uint8_t *recovery_id32, const uint8_t *expected_fingerprint32,
 KlRecoveryCopyScopePort port, uint64_t *out_registration);
uint32_t kl_recovery_copy_scope_register_discard(uint64_t host, uint64_t source,
 uint64_t confirmation, KlRecoveryCopyScopePort port, uint64_t *out_registration);
uint32_t kl_recovery_copy_scope_unregister(uint64_t host, uint64_t registration);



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

/* Local ABI1 new KDBX4.1 vault. Begin BEFORE async dispatch captures generation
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

/* Optional copy extension1, enabled only with copy-product. version is0 in
 * reader and local-only archives. Existing main ABI6/local ABI1 unchanged.
 * All inputs use local scope/credential bounds; out context/state zero on errors.
 * prepare reauthenticates qualified4.0 into a dedicated copy-only session, binds
 * one exact directory/name, prepays bounded candidate and retains NO descriptor,
 * callback, path or original credential string/keyfile. At most16 contexts/image.
 * No source overwrite API. Existing targets are refused by create-no-replace.
 * Every call is synchronous on its originating callback thread; no reentry.
 */
uint32_t kl_copy_abi_version(void);
uint32_t kl_copy_prepare(uint64_t host, uint64_t source, KlLocalScope destination,
    const uint8_t *name, size_t name_len, const uint8_t *password, size_t password_len,
    const uint8_t *keyfile, size_t keyfile_len, uint32_t flags, uint64_t *out_context);
uint32_t kl_copy_create(uint64_t host, uint64_t context, KlLocalScope destination);
/* Explicit same-target fresh-scope transaction recovery and exact byte check.
 * Unknown content is retained/refused. Only verified absence permits retry.
 */
uint32_t kl_copy_reconcile(uint64_t host, uint64_t context, KlLocalScope destination);
/* phase:0 prepared,1 creating,2 reconciling,3 needs reconciliation,4 created.
 * Only metadata. Native must finish its complete accessor before reporting4.
 */
uint32_t kl_copy_state(uint64_t host, uint64_t context, uint32_t *out_phase);
/* After COMPLETE accessor exits with error/revocation, even after inner success,
 * downgrade to uncertainty. Also usable by an observer; no IO gate is acquired.
 */
uint32_t kl_copy_scope_failed(uint64_t host, uint64_t context);
/* Close dedicated session immediately, without waiting for in-flight bulk IO.
 * Preserve destination/journal evidence. lock_all/source revoke/host destroy
 * also invalidate late results and namespace actions; close twice is invalid.
 */
uint32_t kl_copy_close(uint64_t host, uint64_t context);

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
uint32_t kl_quick_platform_register(uint64_t host, uint64_t source, const KlProtectedKeychainCallbacks *callbacks);
/* Cancel/unregister are idempotent exact-scope cleanup, including stale owners. */
uint32_t kl_quick_platform_unregister(uint64_t host, uint64_t source);
uint32_t kl_quick_platform_cancel(uint64_t host, uint64_t source);

#ifdef __cplusplus
}
#endif
#endif

