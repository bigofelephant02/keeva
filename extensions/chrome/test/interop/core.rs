//! Exchange native-message frames with the production extension over anonymous pipes.
#[allow(dead_code, reason = "the shared fixture also serves other Core flows")]
#[path = "../../../../crates/keelune_core/tests/support/mod.rs"]
mod support;

use keelune_core::{AccessPhase, Effect, Zeroizing};
use keelune_platform::LocalIpcEvent;
use serde_json::Value;
use std::{
    io::{BufRead, BufReader, Write},
    path::Path,
    process::{Command, Stdio},
};
use support::{Fixture, PASSWORD};

#[test]
fn extension_pairs_unlocks_and_releases_one_field_once() {
    let mut fixture = Fixture::new();
    let library = fixture.open("/syn/a.kdbx");
    let hosts = "/syn/NativeMessagingHosts";
    fixture.platform.add_directory(hosts);
    fixture.platform.next_directory = Some(hosts.into());
    fixture
        .platform
        .bundle_executables
        .insert("KeeluneNativeMessagingHost".into());
    fixture.run(fixture.core.autofill_authorize_directory());
    fixture.run(fixture.core.autofill_set_enabled(true));
    assert!(fixture.core.autofill_view().listening);
    let connection = fixture.platform.connect("ipc.sock").unwrap();
    fixture.run(fixture.core.autofill_local_event(
        LocalIpcEvent::Connected {
            connection_id: connection.clone(),
            peer: "synthetic-helper".into(),
        },
        0,
    ));

    let client = Path::new(env!("CARGO_MANIFEST_DIR"))
        .join("../../../../crates/keelune_core/tests/chrome/extension.mjs");
    let mut child = Command::new("node")
        .arg(client)
        .stdin(Stdio::piped())
        .stdout(Stdio::piped())
        .spawn()
        .expect("start Node extension test client");
    let mut input = child.stdin.take().unwrap();
    let mut completed = false;
    for line in BufReader::new(child.stdout.take().unwrap()).lines() {
        let message: Value = serde_json::from_str(&line.unwrap()).unwrap();
        let reply = match message["op"].as_str().unwrap() {
            "packet" => fixture.core.autofill_local_event(
                LocalIpcEvent::Message {
                    connection_id: connection.clone(),
                    bytes: Zeroizing::new(serde_json::to_vec(&message["frame"]).unwrap()),
                },
                0,
            ),
            "approve" => {
                let prompt = fixture.core.autofill_view().pairing.expect("native prompt");
                assert!(
                    message["code"] == prompt.code,
                    "pairing displays must agree"
                );
                fixture
                    .core
                    .autofill_decide_pairing(&prompt.pairing_id, true)
            }
            "lock" => fixture.core.lock(),
            "done" => {
                completed = true;
                break;
            }
            _ => panic!("unknown fixture operation"),
        };
        let activate = reply
            .effects
            .iter()
            .any(|effect| matches!(effect, Effect::ActivateWindow));
        fixture.run(reply);
        if activate && fixture.core.autofill_view().pairing.is_none() {
            // Only the user at the simulated native window supplies the vault password.
            assert_eq!(fixture.core.access_view().phase, AccessPhase::Locked);
            fixture.unlock(&library, PASSWORD);
            assert_eq!(fixture.core.access_view().phase, AccessPhase::Unlocked);
        }
        let frames: Vec<Value> = fixture
            .platform
            .sent_frames
            .drain(..)
            .map(|(id, bytes)| {
                assert_eq!(id, connection);
                serde_json::from_slice(&bytes).unwrap()
            })
            .collect();
        serde_json::to_writer(&mut input, &frames).unwrap();
        writeln!(input).unwrap();
        input.flush().unwrap();
    }
    drop(input);
    assert!(child.wait().unwrap().success(), "extension client failed");
    assert!(completed, "extension client stopped before its assertions");
    assert_eq!(fixture.core.autofill_view().client_ids.len(), 1);
    assert_eq!(fixture.core.access_view().phase, AccessPhase::Locked);
}
