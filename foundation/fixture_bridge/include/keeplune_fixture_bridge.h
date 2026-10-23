#ifndef KEEPLUNE_FIXTURE_BRIDGE_H
#define KEEPLUNE_FIXTURE_BRIDGE_H
#include <stdint.h>
#include <stddef.h>
/* Development-only ABI 3 (callback layout changed; rebuild all clients). Never linked by Keeplune.app or product ABI v5.
   All calls synchronous, off main thread in clients. fd is borrowed and MUST
   remain open and scoped throughout the call; no retain/dup/path fallback.
   Fixed synthetic locator vault.kdbx, private directory + exact fixture marker.
   State retains observations only, maximum 32 states; fresh state needs reread.
   Caller must serialize state owner close; close rejects future handle use but
   does not cancel an in-flight Arc. Revoke the native grant to cancel access.

   check returns 0 or 10 (revoked), may use same-thread lease validity check.
   publish invokes action(action_context) exactly once under native grant fence,
   or refuses without invoking. It returns action's result / 10 on revocation.
   action is a sealed rename/link/unlink syscall, no bulk IO/sync/Core callbacks.
   No retention, cross-thread dispatch, registry reentry, exceptions or unwind.
   stage is optional harness injection, invoked outside publication fence:
   0 partial-temp, 1 temp-synced, 2 backup-synced, 3 intent-synced,
   4 before-publish, 5 published, 6 directory-synced, 7 cleaned.

   output zeroed on all failures. Codes: 0 success, 1 invalid arguments,
   2 invalid/closed handle, 3 locator, 4 absent, 5 conflict, 6 resource limit,
   7 unavailable, 8 recovery required, 9 commit uncertain, 10 revoked, 255 panic.
   Revoked NEVER means nothing was written. After 9/10 reconcile with a fresh
   authorized lease before retry or claiming saved. 9 takes precedence over 10.
   If cleanup already finished, intent may be absent and reconcile returns clean;
   do not interpret that as this attempted save succeeding. Core callers must
   retain the attempted snapshot identity for final reconciliation.
   Legacy kltf_run is a standalone storage probe, not tied to any Core session.
   Core commands introduced in ABI 2 add epoch/dirty/publication integration. Product
   save remains unavailable; these symbols must never enter the product archive. */
typedef uint32_t (*kltf_action)(void *);
typedef struct {
    void *context;
    uint32_t (*check)(void *);
    uint32_t (*publish)(void *, kltf_action, void *);
    uint32_t (*stage)(void *, uint32_t);
    /* ABI 3: synchronous notification of observed EACCES/EPERM/EROFS only.
       May run under Core/Native publication locks and more than once. MUST only
       latch a boolean in the current lease; never revoke/call Core/IO here.
       The outer accessor revokes after Rust, lease and scope exit. Preserve
       status9 over any resulting permission/revocation failure. Optional NULL
       declines observation; never reinterpret generic status7 as permission. */
    void (*io_denied)(void *);
} kltf_callbacks;
uint32_t kltf_abi_version(void);
uint32_t kltf_state_new(int32_t fd, uint64_t *output);
uint32_t kltf_state_close(uint64_t handle);
/* operation: 1 observe version, 2 commit (expected=0 create), 3 reconcile.
   observe/reconcile ignore input/expected. reconcile output: clean=1,
   aborted=2, published=3, restored-backup=4. Commit accepts encrypted bytes only. */
uint32_t kltf_run(uint64_t handle, int32_t fd, uint32_t operation,
    const uint8_t *input, size_t length, uint64_t expected,
    kltf_callbacks callbacks, uint64_t *output);
/* Fixed synthetic Core controller (introduced in ABI 2); separate handle namespace from states.
   Maximum 16 controllers / 4 simultaneous opens / 1 command per controller.
   Only public fixture credentials: mode 0 password, 1 combo, 2 keyfile, 3 empty
   password + keyfile; key is the fixed synthetic raw 07 * 32. No arbitrary
   credentials, fields, paths or decrypted output are accepted/exported.

   command: 1 fixed title edit, 2 encode/prepare, 3 Core+Native atomic commit,
   4 read-only actual snapshot reconciliation AFTER separate scoped storage
   recovery, 5 reauthorize the same unlocked model (preserves dirty revisions).
   Namespace lock order is Core -> Native grant -> sealed syscall. Core command
   stage additionally receives 0x201+ before each namespace call OUTSIDE both
   publication locks. Never call Core/registry from inside the publish action.

   output is coarse phase: clean=1, dirty=2, encoding=3, prepared=4, saving=5,
   conflict=6, recovery-required=7, uncertain=8, reopen-required=9. Every error
   zeroes output. New errors: 11 fixture auth, 12 invalid DB, 13 unsupported write
   admission, 14 invalid keyfile. Old errors unchanged.

   control: 1 lock, 2 revoke exact authority cookie, 3 shutdown, 4 close.
   Controls never take the command busy guard and can revoke in-flight work.
   A delayed old cookie returns 10 and cannot revoke a fresh authority.
   Native observers run synchronously OUTSIDE the Native grant mutex. Wrappers
   also revoke queued result delivery with their own transport generation.
   After lock, reconcile then open a new Core context. A shutdown context never
   performs recovery IO; use an independent fresh-authority storage recovery
   followed by a new context. Session lock is not a global filesystem lock. */
uint32_t kltf_core_open(int32_t fd, uint32_t mode, kltf_callbacks callbacks, uint64_t *output);
uint32_t kltf_core_status(uint64_t handle, uint64_t *phase, uint64_t *authority);
uint32_t kltf_core_command(uint64_t handle, int32_t fd, uint32_t operation,
    kltf_callbacks callbacks, uint64_t *output);
uint32_t kltf_core_control(uint64_t handle, uint32_t operation, uint64_t authority);

#endif
