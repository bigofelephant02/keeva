# Apple file capabilities

`FileAccess.swift` is a native read-only capability adapter. URLs and Foundation
bookmarks remain here; Rust continues to own vault, session, editing and storage
decisions. There is no file-path or overwrite addition to Native ABI v5.

`SecurityScopedBookmarks` creates **read-only** security-scoped bookmarks for
already-authorized panel selections and resolves with no UI. Stale bookmarks
require renewed selection; failed scope acquisition has no unscoped fallback.
`NativeFileAccess` retains URLs behind opaque IDs/generations and balances only
successful scope starts. Revoke/shutdown cancels coordinators and rejects results
from already-running reads. Accessors use the coordinator's supplied URL.

Reads are limited to regular files and 32 MiB. An early `lstat` check is necessary:
the Foundation coordinator itself can block on a pre-existing FIFO before our
accessor. The accessor rechecks the file with nonblocking/no-follow open, before/
after descriptor metadata and current named-path identity, and returns encrypted
bytes plus an observation. It does not interpret a KDBX or make dirty/conflict
business decisions. Per registry admission is capped at 64 grants and 4 reads;
this is not the total Rust model/KDF/queue resource budget.

`verify_foundation.py` compiles the Swift 6 harness with warnings as errors. It
checks actual cross-process NSFileCoordinator exclusion and cancellation, bounded
reads, nonregular files, observation changes, revocation, and existing Rust ABI
unlock/page/epoch. Its scope-denial/stale fault cases use an injected backend.

Actual App Sandbox authorization is a separate, interactive acceptance run:

```sh
KEEPLUNE_CARGO_ARGS='--config config/cargo-china.toml --offline' python3 scripts/verify_mac_file_grant.py prepare
python3 scripts/verify_mac_file_grant.py select
# Select only the generated synthetic.kdbx in the system panel.
python3 scripts/verify_mac_file_grant.py restore
python3 scripts/verify_mac_file_grant.py collect
```

The helper is ad-hoc signed with App Sandbox, read-only user selection and app-scope
bookmark entitlements. Both independent launches must fail direct access before
acquiring scope; the selected/saved bookmark then enables the coordinated read
and Rust unlock. The helper accepts only its generated file's exact SHA-256.
It saves opaque bookmark/result files in its own harness container. The SDK/tool
bundle and encrypted fixture stay under ignored `target/mac-file-grant`.

Current evidence: `docs/f2-native-file-access-evidence.json`. This is not Developer
ID signing, notarization, Credential Provider/App Group/Keychain acceptance, OS
permission-removal/stale-bookmark proof, or product write authorization. A path
can still change between the early type check and Foundation's own access; hostile
namespace races and file-provider/network-volume behavior require further audit.
`ReadSourceBinding.swift` connects grant revocation to Rust source/session invalidation.
Begin a Rust read ticket before native IO; publish the encrypted snapshot through
ABI v3 and unlock its read-only StorageProvider. Every accepted refresh invalidates
prior source sessions. Drop revokes the source; lock_all removes registrations.
See ADR 014 and `docs/f2-source-binding-evidence.json` for limits and tests.
The new binding was tested in the unsandboxed harness; the prior App Sandbox
results above used the direct-byte ABI path and were not rerun for this binding.
ABI v4 adds bounded host invalidation polling and atomic lifecycle snapshots (ADR 015),
verified by static/dynamic Swift consumers. Flutter event scheduling, save/dirty/
recovery and total resource budgets remain pending.

ABI v5 adds coarse per-session write restrictions (ADR 018). All current sources
remain read-only; the query cannot grant write access or enable a commit.

`WriteDirectoryAccess.swift` is a separate directory authority primitive (ADR 019).
It requests explicit read-write directory selection, never upgrades FileCapability,
and provides synchronous scoped/ coordinated borrowed-FD leases. Bulk staging is
revocable; short atomic publication is serialized with revoke. Revocation cannot
roll back an earlier publication. No Core save state lives here and this file is
not linked into the main app target or a product writer.

Actual sandbox evidence uses `verify_mac_write_grant.py` prepare/select/restore-readonly/
restore-write/collect. It selects only a new marker-pinned synthetic directory and
proves read-only bookmarks cannot write even with forged local intent metadata.
The three independent launches and native races passed; see
`docs/f2-write-authority-evidence.json`. Rust transaction/epoch integration remains.

ADR 038 introduces product ABI v6 selected-entry metadata, explicit field reads and whole-document unprotected title/username/URL search. The macOS bridge uses the existing source unlock credential flags for keyfile-only/combined unlock, and handles clipboard writes without returning copied values to Dart. Native owns screen/sleep/termination notification and clipboard lifecycle wiring; actual OS behavior still needs separate acceptance. No production file writer is added. The standalone synthetic bridge remains ABI3 and stays out of the app.
# 正式本地保存接线

LocalWriteBinding.swift使用可选正式本地扩展ABI1（主ABI10兼容），只持Native授权和observer，Core持有dirty／revision／恢复及保存结果。默认reader不链接该扩展，主应用尚未加入此文件；正式静态库通过local-product特性单独构建。不得把foundation/fixture_bridge接入产品。

原库与私有恢复目录都在每次同步调用中借用lease，callbacks不留存；权限拒绝仅latch，完整accessor结束后才撤销。Swift在Native accessor之外处理Core错误，保存后的外层失败保留不确定状态；新授权需先核对已知事务再重绑，不能自动覆盖未知外部内容。完整合同与实际证据见ADR043、docs/macos-native-local-evidence.json；新验证不等同实际App Sandbox／GUI验收。


`RecoveryWorkspace.swift` 提供应用自有0700目录、不可覆盖的随机来源ID与受版本校验的bookmark定位记录，绝不存主密码／字段。仅平台定位状态，不能自行决定恢复或已保存。`openForCurrentApplication()` 从OS容器与当前bundle启动；内部harness使用新建合成根，不调用用户容器。外部密码库仍须独立目录写授权；文件移动的重新关联和草稿放弃清理尚未实现。独立正式沙盒链路见ADR044，主应用尚未编入此平台模块／正式保存绑定。

ADR045新增正式 `inspectRecovery`／`retireRecovery`：Native封装完整加密envelope观察，只接受用户明确确认的那一份；调用前必须锁定编辑会话。旧观察／损坏／未清理事务不得覆盖新修改；加密归档保留，不提供永久清除。外层scope在撤下后失败也保留CommitUncertain，先重新检查实际状态。主应用尚未编入此绑定／开放编辑。

ADR046：主应用现已编入上述正式模块并链接独立local-product归档，接通合格4.1字段编辑／保存、恢复／放弃与关闭选择；前述“未编入”描述仅对应早期阶段。4.0仍只读，原主应用运行包未替换。实际GUI与最终源nonce硬化的验证范围分别见docs/macos-desktop-editing-evidence.json。

ADR049：`UpgradeCopyBinding.swift`使用独立copy-product归档的可选copy ABI1，提供明确4.0副本重新认证、create-only保存与确切目标重授权核对，不编入当前主Runner。四认证及24组独立保真见docs/macos-native-copy-evidence.json；真实沙盒和另存UI仍待完成。


## Attachment operations (main ABI10 / local extension1)

Attachment pages return only names, byte counts, session epoch and revision. Add
lends a selected file's bounded bytes to the formal local mutation; remove uses
`remove_attachment` with the exact directory revision. Both persist encrypted
recovery before acceptance and append the complete former entry to history.

The explicit export port borrows the Core model bytes directly, with no attachment
buffer in Dart or Swift. The scoped destination is a new file only. Stage/write/
sync never hold Core state; the final sealed hardlink takes Core state before the
Native grant publication lock. Lock/close/replacement invalidates late publication
and responses. Normal failure removes the private pending plaintext file; abrupt
process exit can leave it in the explicitly selected export directory. Scope or
sync failure after attempted publication is uncertain (15), never reported as
success. Existing files and symbolic links cannot be overwritten. GUI callbacks
still require the same session, generation, entry and route. Synthetic tests and
helpers remain outside the product bundle.


## Credential changes (main ABI10 / local extension1)

`changeCredentials` borrows the new password/keyfile through the scoped recovery
accessor and requires the exact observed revision. Rust accepts a new encoding
key only together with a verified, durably encrypted draft. The original file
keeps the former credentials until explicit save; an unsaved draft is restored
directly with the latest credentials, even while the original still uses the old
key. No old password is needed or retained by the platform to perform recovery.
Only the unlocked Rust model owns key-equivalent components. Native/Dart transient
string/buffer copies cannot all be guaranteed erased, and no credentials are
persisted in locators, settings or recovery metadata.

The picker guards against using the database itself or reserved managed backup/
transaction names as a keyfile. File identity is checked through authorized read
observations as well as normalized spelling, so a different name for the same
file cannot bypass the database check. Managed names are excluded in any folder
to avoid parent-directory aliases. These checks also protect vault creation.

The UI shows the resulting authentication combination and manual-save semantics.
Lock, source replacement, missing events and snapshot invalidation clear current
editors and proposed-credential fields, close the route and reject late results.
Default Native reader builds do not expose the credential-changing symbol.


## System lock event delivery

`SystemLockEvents.swift` observes revocation events without a main-operation-queue
hop. Main-thread delivery is immediate; delivery from another thread is enqueued
on the main run loop's common modes so a nested native file panel does not defer
the callback until its enclosing main-queue block returns. The helper does not
inspect or retain notification payloads. Callers retain the observer token,
remove it from the originating center, and capture their owner weakly; removing
an observer does not retroactively cancel an already scheduled run-loop action.
The app routes screen lock, session inactivity, sleep and termination through
this helper. Rust epoch/generation revocation and encrypted accepted drafts are
unchanged. Private-center nested-loop regression is not evidence of actual
physical sleep or screen-lock event delivery; those remain separate GUI checks.


## Explicit website opening

`WebsiteLink.swift` allows bounded HTTP(S) addresses only, with a host and valid
port, and refuses embedded credentials or control characters. CoreBridge reads
only the selected entry's URL through the existing Rust field API. Transport
generation, active session/epoch and the exact returned revision are rechecked
on the main thread immediately before the OS handoff. Flutter sends identity
only and receives a boolean acknowledgement or an actionable error, never the
address. The policy is also checked at the launch boundary. No clipboard or
password request is used. Once handed to the default browser, an already-started
external open cannot be recalled by locking this app. Internal harnesses inject
a launch closure and never open a browser or make a network request.


## Custom field removal

The existing local ABI1 mutation JSON additionally accepts
`{kind:remove_field,id,name,revision}`. The Rust application checks the exact
model revision before staging. The adapter refuses standard fields, missing
fields and recycled entries, reserves the complete prior-entry/history growth
before cloning, and appends the pre-removal snapshot. Acceptance still requires
the durable encrypted recovery record; failures do not publish a partial model.
No field values are needed by the UI or mutation payload. Field removal is
recoverable by restoring the entry's historical version; it is not a purge of
historical secrets. The C layout and local extension version are unchanged.

## Interactive field limits

`FieldInputLimits.swift` validates entry creation and field edits before the
formal local bridge accepts them: names at most 4096 UTF-8 bytes and values at
most 8192. The header publishes these transport bounds without changing ABI
layout or version. Rust's current/history field readers retain the same 8192
byte limit; oversized imported values stay intact in storage and history.
The bridge returns an actionable field-specific error without logging content.
Neither history restoration nor unrelated mutation commands are narrowed by
this UI policy. All results still use the existing generation/epoch revocation
gate; a failed input check cannot advance the business revision.


## Concealed macOS input

Hidden fields use public NSSecureTextField platform views. The view creation
arguments contain a task label and existing bridge privacy context only.
NativeSecureInputLifecycle rejects wrong-context, replayed and revoked
operations; CoreBridge resets revoke all controls synchronously before UI
notification. View disposal clears the native editor; explicit reveal keeps the
parent UI controller. No credential persistence or business authority is added.
The Dart protocol serializes controller replacements, fences native edits and
defers submission while a replacement is in flight. Initialization failure
disables input rather than falling back to the generic Flutter semantics proxy.
See ADR087 for native accessibility evidence and remaining GUI limitations.

The explicit discard path also synchronously revokes native inputs before its
UI notification. Conflict reload may derive a fresh read-only file bookmark
while borrowing an existing selected directory lease; it never derives write
authority from the old file reader. The existing generation publication gate
remains mandatory before opening the refreshed location (ADR092).


Secure input focus requests are consumed once. A weak UI-only owner prevents
reattached inactive fields from stealing the active editor. Actual AppKit
become-first-responder events announce focus before typing. A transient
compositor detach preserves the active field and bounded insertion selection;
end-edit notifications are deferred and fenced against renewed focus and
revocation. Run `python3 scripts/verify_native_secure_input.py` after building
the Mac application. This separately links the product adapter to the built
Flutter framework and creates only its own offscreen AppKit controls, without
global AX, keyboard injection, databases or other-app access. It is not a
substitute for user GUI input verification; see ADR093.
