# Internal GUI roundtrip comparison

This tool consumes snapshots from actual synthetic GUI operations. It does not
automate a GUI or constitute GUI evidence on its own, and never enters Keelune.
Run `python3 scripts/interop/verify_keepass_engine.py` first to verify unchanged pinned
KeePass sources and build `EngineProbe.dll`. The .NET runtime is a development
verification dependency only.

Build with that runtime, directing output and intermediate files into `target`:

```sh
target/interop-tools/dotnet/dotnet build foundation/interop/gui/GuiRoundtrip.csproj --ignore-failed-sources -p:BaseIntermediateOutputPath="$PWD/target/interop-tools/gui-roundtrip-obj/" -o target/interop-tools/gui-roundtrip-bin
```

Invoke `GuiRoundtrip.dll BEFORE AFTER xc` for the independent client's title
edit and `GuiRoundtrip.dll BEFORE AFTER keeplune` for Keelune's subsequent note
edit. Both input directories must carry `.keeplune-interop-fixture` containing
`synthetic-only-v1` followed by a newline. The two edit modes use the fixed marked-fixture credential. Do not point this tool at real databases or credential files.

Every pre-existing field value/protection flag, parent group, history snapshot,
current/history attachment byte sequence and public custom header is compared.
Each intended edit must append exactly one complete previous-entry snapshot.
Volatile GUI navigation timestamps and unrelated presentation metadata are not
claimed to be compared by this tool.

In the observed XC stage, missing empty **standard** fields are materialized
and attachment memory protection changes from false to true. These are counted
explicitly, with reverse flag changes refused. Existing/custom fields remain
strict. Keelune's stage must preserve exact attachment flags as received; it
does not receive that normalization allowance. Normalization counts are not
claims that those XC serialization bits were unchanged.

In-memory negative probes alter a protected custom field, historical-only
attachment bytes, and an empty custom-field key. Keelune's stage additionally
tests attachment-protection weakening. Each must fail the expected comparison.
No negative probe writes a database. Output contains only categories and counts,
never XML, values, master passwords or decrypted projections.

Actual application isolation, signing adjustments and GUI observations for the
2026-10-26 run are recorded in ADR086 and its evidence. Packaged KeePass GUI,
other platforms and full-product acceptance remain separate.

## Credential change snapshots

`GuiRoundtrip.dll BEFORE AFTER credentials` reads the new synthetic password
from standard input; the baseline uses the fixed fixture credential. Both
parents require the synthetic marker. Never supply a real password or database.
The comparison uses the existing pinned official engine canonical projection,
normalizes only the intended MasterKeyChanged timestamp, and separately checks
current/history attachment protection and bytes. No entry history may be added
or removed. Cipher and compression are also preserved. Five in-memory negative
probes must fail the expected field/header, binary-byte, binary-protection or
history check. The official engine then saves a fresh 4.1 file under a generated
`independent-credential-roundtrip-*.kdbx` name alongside AFTER and reopens it with
the new synthetic credential; existing files are never overwritten. Output
contains no credential, XML or field values. This is independent preservation
evidence for user-completed GUI operations, not a GUI test by itself (ADR094).
