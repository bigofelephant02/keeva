# Chrome autofill probe

This internal verification runs installed Google Chrome on macOS with a temporary profile and a loopback HTTPS form. Standalone mode uses an in-memory synthetic KDBX. Signed Release mode opens a generated KDBX in the app's separate verification container. Both modes use the extension from `apps/chrome`.

Run from the repository root with Node 22 or later and Chrome with the DevTools extension testing commands.

```sh
cargo build --locked -p vault_kdbx --features chrome-autofill-probe --example chrome_autofill_probe
node tools/chrome_autofill_probe/verify.mjs target/debug/examples/chrome_autofill_probe
```

The browser uses Native Messaging to start a relay. The relay forwards bounded frames to a Unix socket in the temporary directory. The probe host reuses `CoreHost` unlock, document revision and lock behavior. The Application layer owns exact HTTPS origin matching, document binding, expiration and one-time credential release. Chrome reports the current tab and document and pins injection to the authorized document. The harness checks DOM results and counts credential replies without printing field values.

The standalone command uses the synthetic host. The signed mode below instead uses the existing session of the sandboxed Keelune Release.

## Signed Release

Find the ID Chrome assigns to the checkout's unpacked extension.

```sh
node tools/chrome_autofill_probe/verify.mjs --extension-id
```

Use an Apple code signing identity to build Keelune with the exact ID. A basic ad-hoc build has no active Chrome registration. For a synthetic GUI run, add `--chrome-verification` to the following command. That switches the app to a separate identity and sandbox container.

```sh
python3 scripts/run_macos.py --build-only \
  --chrome-identity "$KEELUNE_CHROME_SIGNING_IDENTITY" \
  --chrome-extension-id "$KEELUNE_CHROME_EXTENSION_ID"
```

To test the signed verification bundle, pass its path as the second argument to `verify.mjs`. The test registers only inside its temporary Chrome profile. Follow the prompts to unlock the generated fixture and lock it again through Keelune. The harness expects two matched candidates, a valid fill, a same-origin navigation refusal, a tab switch refusal, and a locked-session refusal. It checks values in the browser and reports only outcomes.

To enroll an installed Chrome extension in another Chrome profile, register the signed app at its final path using `scripts/macos_chrome_autofill.py` with an explicit `--chrome-profile` user data directory. The runtime verifies the browser and peer app identities. A store release needs its own stable extension ID and release signing.
