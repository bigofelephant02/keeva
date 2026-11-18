# Chrome autofill probe

This internal verification runs installed Google Chrome on macOS with a temporary profile, a loopback HTTPS form, and a Keelune Core host restricted to an in-memory synthetic KDBX. The release application and the normal Chrome profile are outside the probe. The probe feature and extension are development fixtures.

Run from the repository root with Node 22 or later and Chrome with the DevTools extension testing commands.

```sh
cargo build --locked -p vault_kdbx --features chrome-autofill-probe --example chrome_autofill_probe
node tools/chrome_autofill_probe/verify.mjs target/debug/examples/chrome_autofill_probe
```

The browser uses Native Messaging to start a relay. The relay forwards bounded frames to a Unix socket in the temporary directory. The probe host reuses `CoreHost` unlock, document revision and lock behavior. The Application layer owns exact HTTPS origin matching, document binding, expiration and one-time credential release. Chrome reports the current tab and document and pins injection to the authorized document. The harness checks DOM results and counts credential replies without printing field values.

This transport is for the synthetic host. A release integration needs an authenticated connection to the existing sandboxed application session, under the release signing and distribution configuration.
