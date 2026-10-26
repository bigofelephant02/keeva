# Internal GUI roundtrip comparison

This tool consumes snapshots from actual synthetic GUI operations. It does not
automate a GUI or constitute GUI evidence on its own, and never enters Keeplune.
Run `python3 scripts/verify_keepass_engine.py` first to verify unchanged pinned
KeePass sources and build `EngineProbe.dll`. The .NET runtime is a development
verification dependency only.

Build with that runtime, directing output and intermediate files into `target`:

```sh
target/interop-tools/dotnet/dotnet build foundation/interop/gui/GuiRoundtrip.csproj --ignore-failed-sources -p:BaseIntermediateOutputPath="$PWD/target/interop-tools/gui-roundtrip-obj/" -o target/interop-tools/gui-roundtrip-bin
```

Invoke `GuiRoundtrip.dll BEFORE AFTER xc` for the independent client's title
edit and `GuiRoundtrip.dll BEFORE AFTER keeplune` for Keeplune's subsequent note
edit. Both input directories must carry `.keeplune-interop-fixture` containing
`synthetic-only-v1` followed by a newline. Only the marked fixture credential is
accepted. Do not point this tool at real databases or credential files.

Every pre-existing field value/protection flag, parent group, history snapshot,
current/history attachment byte sequence and public custom header is compared.
Each intended edit must append exactly one complete previous-entry snapshot.
Volatile GUI navigation timestamps and unrelated presentation metadata are not
claimed to be compared by this tool.

In the observed XC stage, missing empty **standard** fields are materialized
and attachment memory protection changes from false to true. These are counted
explicitly, with reverse flag changes refused. Existing/custom fields remain
strict. Keeplune's stage must preserve exact attachment flags as received; it
does not receive that normalization allowance. Normalization counts are not
claims that those XC serialization bits were unchanged.

In-memory negative probes alter a protected custom field, historical-only
attachment bytes, and an empty custom-field key. Keeplune's stage additionally
tests attachment-protection weakening. Each must fail the expected comparison.
No negative probe writes a database. Output contains only categories and counts,
never XML, values, master passwords or decrypted projections.

Actual application isolation, signing adjustments and GUI observations for the
2026-10-26 run are recorded in ADR086 and its evidence. Packaged KeePass GUI,
other platforms and full-product acceptance remain separate.
