# Independent KeePass engine tooling

Development acceptance tooling only. Nothing here is linked into Keelune.
The external GPL KeePass 2.61.1 source stays under ignored `target/interop-tools`;
its license is in that source archive. The SDK and NuGet cache also stay there.

Run on Apple Silicon macOS:

```sh
python3 scripts/prepare_keepass_interop.py
python3 scripts/interop/verify_keepass_engine.py
KEEPLUNE_CARGO_ARGS='--config config/cargo-china.toml --offline' python3 scripts/interop/verify_keepass_preservation.py
```

Provenance: [official source checksum](https://keepass.info/integrity.html),
[official source download](https://keepass.info/download.html), and
[Microsoft SDK release metadata](https://builds.dotnet.microsoft.com/dotnet/release-metadata/10.0/releases.json).
Both archives are pinned and checked before use. Every compiled upstream C# file
is checked against the verified ZIP; extra/missing/modified source files fail.

The original project targets .NET Framework and Windows Forms. This test project
compiles the unmodified library files for .NET 10, excluding assembly metadata,
UI translation files, MessageService, MonoWorkarounds and FileTransactionEx.
Headless.cs supplies narrow replacements: UI and file transactions throw;
Mono-specific workarounds return false on this .NET runtime. Unsupported Windows
ProtectedMemory calls throw (the upstream Unix path does not use them). The
upstream secure RNG remains in use; optional cursor entropy is unavailable.
System.Drawing.Common and ProtectedData provide compile-time API compatibility;
image rendering, DPAPI, GUI and transaction code are not acceptance targets.
No KDBX/XML serialization or cryptographic algorithm source is changed.

The in-memory runtime probe saves/loads rich synthetic 4.1 data and rejects nine
semantic mutations (including protected-state loss, reserved-key change, custom
timestamp change, history order and history-only attachment bytes). The separate
matrix creates 24 marked temporary fixtures with this engine: three KDFs, two
ciphers, password/composite/keyfile-only/empty-password-composite credentials.
Rust reads and saves each to a new file; the independent engine compares contents,
resaves the result, and Core reopens it. KeePassXC also reads, exports, compares
and checks current attachment bytes. KDF settings are cheap synthetic fixtures.
The comparator also covers all seven public-custom-data wire types outside XML.

KeePass comparison normalizes dictionary order and binary-pool IDs, retaining
actual byte hashes, protected-string flags, all metadata and history/group order.
Generator/HeaderHash are excluded. `_LAST_MODIFIED` is compared exactly here;
the separate KeePassXC export comparator excludes that parser-generated value.
Plain XML never leaves process memory. Comparisons report only element paths.
`verify_unknown_preservation.py` uses a fixture-only mutator to insert unknown
elements, attributes or comments and re-authenticate a fixed synthetic AES file.
It calls pinned upstream private key helpers through reflection and never changes
upstream sources. Its IV reuse is intentional adversarial fixture machinery;
it must not become product code or accept user credentials. Only encrypted files
and structural diagnostics leave the process.

This remains a headless engine run, not packaged KeePass GUI/platform acceptance
or the complete F2 gate. Product write eligibility and real-path concerns remain
separate acceptance work.
