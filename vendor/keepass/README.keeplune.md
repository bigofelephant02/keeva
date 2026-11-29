# Keeplune bounded-read and preservation patch

This directory vendors MIT-licensed `keepass` 0.17.0. `UPSTREAM.json` records the
registry archive checksum and file hashes, verified against the cached registry
archive when introducing this patch. `keeplune.patch` is the complete diff from
those files. The former vendor verification script was removed; a replacement
must reverse the diff against the upstream fingerprints and reapply it byte-for-byte.
Do not edit the baseline fingerprints when updating a local patch; regenerate the
diff and review it.

Changes:

- 2026-11-29: `Database::kdbx4_roundtrip_matches` compares a candidate readback
  with the edited model. It maps sparse binary IDs to their serialized pool
  positions and removes derived reverse references from the comparison.
  Historical entries inherit their current entry's parent at read time.
  The comparison checks attachment bytes, protection and links, as well as
  the rest of the modeled database. The standalone XML extraction test uses an
  in-memory synthetic database because the package omits the upstream fixture.

- 2026-10-29: opt-in `edit_entry_attachments_without_history` applies already
  validated adapter draft removals/additions after one caller-owned snapshot.
  It validates all references before mutation, rebuilds current/history reverse
  references, and keeps old pooled binaries for history. It never appends an
  extra history record per attachment; upstream tracked editing is unchanged.

- Opt-in `Database::parse_kdbx4_limited` for read-only KDBX 4.0/4.1 adapters. The
  caller must preflight outer headers and KDF parameters. Upstream APIs retain
  their original behavior and are not used by Keeplune's production read path.
- Bounded gzip/no-compression output, followed by an adapter validation callback
  before allocating inner-header attachments or deserializing recursive XML. The
  synchronous callback is borrowed with a Rust lifetime so an adapter can collect
  coarse write restrictions without global/thread-local state or a second KDF;
  the parser never retains that callback.
- Cumulative decoded binary budget, including legacy XML gzip binaries, with
  `DatabaseOpenError::ResourceLimit` mapping. No cryptographic algorithms changed.
- Preserve the standard `MasterKeyChangeForceOnce` metadata flag in the model,
  XML reader and writer. Independent KeePass-generated fixtures exposed its
  previous silent loss; a focused test covers true/false/absent, and the external
  24-case matrix verifies the true flag together with the richer contents.
- Six directed unit tests for metadata preservation, decompression boundaries/CRC and cumulative XML
  binary limits. Removed unused native dev-dependencies from the packaged
  manifest: they are not referenced by packaged source, and one now requires a
  newer Rust than this project's locked toolchain. A separate Cargo.lock pins
  standalone patch tests; the workspace lock pins production dependencies.

Run the six focused patch unit tests with
`cargo test --manifest-path vendor/keepass/Cargo.toml --target-dir target/vendor-tests --lib --features save_kdbx4 --locked`. Independent interoperability still needs actual
clients. This patch does not establish write preservation or complete memory
zeroization. Reassess it when upgrading the codec, and prefer an upstream bounded
API once one provides equivalent guarantees.

2026-10-22: opt-in History::append_entry preserves KeePass chronological history when editing synthetic fixtures; existing add_entry/track_changes behavior is unchanged. The adapter temporarily takes existing history before cloning the current snapshot to avoid recursively copying all prior histories. No crypto/KDF algorithm changes.

2026-10-26: opt-in `Database::prune_entry_history_oldest` drops only adapter-selected oldest snapshots, rebuilds resource references and removes binary pool members orphaned by that trim. Shared and previously unreferenced binaries are preserved. The adapter computes KDBX history count/byte policy; the vendor method does not reinterpret metadata or change upstream `track_changes` behavior.

2026-10-22: opt-in capacity-based heap charging covers retained model containers,
protected values, histories, pooled binaries/icons and metadata without copying
or logging contents. A separate reviewed resource_charge.rs file is included in
the full reversible patch; UPSTREAM.json is unchanged. The synthetic title edit
adapter reserves a conservative clone/growth charge before mutation and can pop
the latest appended history for transactional rollback. Existing prepend APIs
are unchanged; no cryptographic algorithm changes. Six directed patch tests now
run in Foundation. Charges include container allowances and are not allocator
RSS or temporary parse/encode peak guarantees; re-audit on codec/toolchain upgrades.

2026-10-22: opt-in Kdbx4SaveLimits/save_kdbx4_limited bounds XML, complete
inner payload and compressed output while writing. A capped-capacity fallible
sink avoids a complete XML String-to-Vec copy; gzip finalization is also bounded.
Intermediate owners are dropped after their stages. Existing save has no new
limits; cipher/KDF/HMAC algorithms are unchanged. Three additional directed
tests (nine total) cover escaped XML, payload/attachment and gzip/raw boundaries
and successful reopen. DTO creation, sparse attachment renumbering, header
sub-buffers, cipher/HMAC staging and parse transient peaks still need separate
accounting; this does not establish total RSS or production write qualification.

2026-10-22: limited save streams the identical HMAC block framing from borrowed
ciphertext to its staging writer; no complete framed Vec. Single data block and
authenticated terminator layout, key derivation and HMAC implementation remain
unchanged. Legacy save retains the original Vec writer for differential checks.
Two new directed tests (11 total) cover byte equality, reader authentication,
64 KiB write bounds, short/Interrupted/zero/failing writes including terminator.
DTO, attachment copies/renumbering and parse scratch budgets remain pending.

2026-10-22: limited save borrows attachment Value buffers with a Database lifetime
and maps sparse IDs only in the output XML DTO, recursively through groups and
histories. No complete model clone or pooled binary clone for this path. Legacy
owned API remains unchanged; dangling references fail. A new directed test
(12 total) covers pointer identity, unchanged source charge/IDs, protected and
history-only/shared attachments, exact legacy XML, refusal and actual reopen.
Other DTO conversions, header buffers and parse/encode scratch still need admission.

2026-10-22: reviewed xml_db/allocation_charge.rs adds prospective pinned XML
conversion capacity charges, with checked arithmetic, history/container growth,
protected/base64 fields, tags, autotype, custom data, icons and metadata. Borrowed
pooled attachment data is excluded. limited save checks conversion_bytes before
header/KDF/DTO work; legacy save is unchanged. Fees are policy capacity allowances,
not allocator/RSS or KDF/parse/stage-memory proof. Re-audit on dependencies/layout
changes. 13 directed tests include fee boundary/zero output and category growth.
Both added source files must disappear when reversing the full patch.

2026-10-22: read-side xml_read_allocation_charge computes prospective pinned
DTO/model capacity allowances from caller-validated XML/node/binary counts.
Core reserves its own pool in validate_payload before inner-header/model work;
this does not make legacy parse APIs or other callers automatically budgeted.
Verified ciphertext and compressed owners now drop immediately after their
stages, before the callback. Algorithms/format remain unchanged. 14 directed
tests include read-fee arithmetic/layout growth/overflow. Fees are not allocator
RSS or pre-authentication/KDF/decryption/decompression qualification.

Keeplune session-key support adds DatabaseKey::with_password_digest for exactly
one standard SHA-256 password key element. It does not add a KDF/cipher or change
the composite-key hash. The adapter may retain this key-equivalent secret for an
unlocked model; no plaintext password or original keyfile needs to be retained.
DatabaseKey Debug now redacts all components. Replacement digest/keyfile data is
zeroized where owned; this does not promise every compiler/OS copy is erased.
The complete patch and upstream checksums remain independently reversible.

- Opt-in bulk permanent deletion with per-object tombstones, reference cleanup,
  preserved shared current/history binaries and removal of newly orphaned data.
  It reads actual attachment references rather than relying on derived indexes;
  callers prepay bounded traversal and map growth. Existing remove APIs are unchanged.

## Patch refresh: 2026-10-31

The reviewed patch now includes the previously committed history deletion
(`a8a4b4b`), custom-icon built-in fallback preservation (`7550227`), and bounded
structural inverse primitives (`f870b0c`). The latter adds
`src/db/types/structural.rs` and its module declaration; it preserves exact
placement, identity and owned tombstone witnesses used by the adapter. The
history deletion and inverse helpers are opt-in APIs; the icon correction
preserves the original fallback during serialization instead of discarding it.

To refresh this diff, the known increments since the preceding patch revision
`e66dfbf` were reversed in a temporary source copy, then the old patch was
reversed. All 58 original files matched the unchanged `UPSTREAM.json` SHA-256
fingerprints before generating a fresh diff against the current reviewed source.
The new patch was applied and reversed again, checking all original bytes and
all three explicitly enumerated added files. No codec source or upstream
fingerprint was changed by this refresh.

The shared KDBX 4 writer accepts 4.0 and 4.1 and writes the configured minor
version before calculating the header hashes. For 4.0 it omits the default
password-quality element and refuses models with non-default quality flags,
group tags, or custom-icon/custom-data metadata requiring 4.1. Existing previous
parent references remain representable in both versions. The bounded writer
uses the same size limits and encryption path for both versions.
