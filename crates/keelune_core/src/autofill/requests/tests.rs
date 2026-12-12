use super::lease::LIFETIME_MS;
use super::protocol::SUMMARY_CHARS;
use super::*;
use crate::autofill::OTP_FIELD;
use keepass::db::fields;
use serde_json::{Value, json};

#[derive(Default)]
struct Client {
    requests: Requests,
    slot: UnlockSlot,
}
impl Client {
    fn handle(&mut self, input: &[u8], vault: Vault<'_>, now: u64, caps: u32) -> Action {
        self.requests
            .handle(input, vault, now, caps, &mut self.slot)
    }
}
impl std::ops::Deref for Client {
    type Target = Requests;
    fn deref(&self) -> &Requests {
        &self.requests
    }
}
impl std::ops::DerefMut for Client {
    fn deref_mut(&mut self) -> &mut Requests {
        &mut self.requests
    }
}

const REQUEST: &str = "AAAAAAAAAAAAAAAAAAAAAA";
const OTHER: &str = "AQEBAQEBAQEBAQEBAQEBAQ";
const SITE: &str = "https://login.example.com";
const OTP: &str = "otpauth://totp/Synthetic?secret=GEZDGNBVGY3TQOJQGEZDGNBVGY3TQOJQ&digits=8";

fn database() -> Database {
    let mut db = Database::new();
    let mut root = db.root_mut();
    let mut entry = root.add_entry();
    entry.set_unprotected(fields::TITLE, "Synthetic title");
    entry.set_unprotected(fields::URL, SITE);
    entry.set_unprotected(fields::USERNAME, "fixture user");
    entry.set_protected(fields::PASSWORD, "fixture password");
    entry.set_protected(OTP_FIELD, OTP);
    db
}
fn open(db: &Database) -> Vault<'_> {
    Vault::Open {
        epoch: 3,
        generation: 17,
        library: "test library",
        database: db,
    }
}
fn locked() -> Vault<'static> {
    Vault::Locked {
        epoch: 3,
        library: "test library",
    }
}
fn ctx() -> Value {
    json!({"topOrigin":SITE,"frameOrigin":SITE,"tabId":10,"frameId":2,"documentId":"frame-document","topDocumentId":"top-document"})
}
fn query(fields: &str) -> Value {
    json!({"type":"query","requestId":REQUEST,"context":ctx(),"fieldSet":fields,"intent":"fill"})
}
fn release(q: &Value, item: &Value) -> Value {
    json!({"type":"release","requestId":q["requestId"],"context":q["context"],"fieldSet":q["fieldSet"],"intent":q["intent"],"entryToken":item["entryToken"]})
}
fn send(r: &mut Client, msg: &Value, v: Vault<'_>, now: u64) -> Action {
    r.handle(&serde_json::to_vec(msg).unwrap(), v, now, 7)
}
fn body(action: Action) -> Value {
    let Action::Reply(raw) = action else {
        panic!("expected native response");
    };
    serde_json::from_slice(&raw).unwrap()
}
fn response(r: &mut Client, msg: &Value, v: Vault<'_>, now: u64) -> Value {
    body(send(r, msg, v, now))
}
fn choose(r: &mut Client, q: &Value, v: Vault<'_>, now: u64) -> Value {
    let items = response(r, q, v, now);
    assert!(items["type"] == "candidates" && items["items"].as_array().unwrap().len() == 1);
    release(q, &items["items"][0])
}

#[test]
fn username_password_combination_and_current_code_are_independent_one_use_grants() {
    let db = database();
    let mut r = Client::default();
    for (set, keys) in [
        ("username", vec!["username"]),
        ("password", vec!["password"]),
        ("usernamePassword", vec!["username", "password"]),
        ("totp", vec!["totp"]),
    ] {
        let pick = choose(&mut r, &query(set), open(&db), 1);
        let result = response(&mut r, &pick, open(&db), 59_999);
        assert!(result["type"] == "released");
        let fields = result["fields"].as_object().unwrap();
        assert!(fields.len() == keys.len() && keys.iter().all(|key| fields.contains_key(*key)));
        for key in keys {
            let expected = match key {
                "username" => "fixture user",
                "password" => "fixture password",
                "totp" => "94287082",
                _ => unreachable!(),
            };
            assert!(fields[key] == expected);
        }
        assert!(response(&mut r, &pick, open(&db), 59_999)["code"] == "denied");
    }
}

#[test]
fn summaries_exclude_protected_text_and_nested_recycle_entries() {
    let mut db = database();
    let mut root = db.root_mut();
    let mut second = root.add_entry();
    second.set_protected(fields::TITLE, "hidden title");
    second.set_protected(fields::USERNAME, "hidden user");
    second.set_protected(fields::PASSWORD, "hidden password");
    second.set_protected(fields::URL, "https://mail.example.com");
    let mut bin = root.add_group();
    let bin_id = bin.id().uuid();
    let mut nested = bin.add_group();
    let mut recycled = nested.add_entry();
    recycled.set_unprotected(fields::URL, SITE);
    recycled.set_unprotected(fields::USERNAME, "recycled user");
    db.meta.recyclebin_uuid = Some(bin_id);
    let mut r = Client::default();
    let mut q = query("username");
    let results = response(&mut r, &q, open(&db), 1);
    let list = results["items"].as_array().unwrap();
    assert_eq!(list.len(), 2);
    assert!(list[0]["matchLevel"] == "host" && list[1]["matchLevel"] == "site");
    assert!(list[0]["hasTotp"] == true && list[1]["hasTotp"] == false);
    assert!(list[1]["title"] == "" && list[1]["username"] == "");
    assert!(list.iter().all(|item| item.as_object().unwrap().len() == 5));
    q["requestId"] = json!(OTHER);
    for text in [
        "hidden title",
        "hidden user",
        "hidden password",
        "recycled user",
        SITE,
    ] {
        q["search"] = json!(text);
        r.clear();
        assert!(
            response(&mut r, &q, open(&db), 1)["items"]
                .as_array()
                .unwrap()
                .is_empty()
        );
    }
}

#[test]
fn manual_search_requires_confirmation_for_selected_entry_and_origins() {
    let db = database();
    let v = open(&db);
    let mut r = Client::default();
    let mut q = query("password");
    for key in ["topOrigin", "frameOrigin"] {
        q["context"][key] = json!("https://other.example.org");
    }
    assert!(
        response(&mut r, &q, v, 1)["items"]
            .as_array()
            .unwrap()
            .is_empty()
    );
    q["requestId"] = json!(OTHER);
    q["search"] = json!(" FIXTURE user ");
    let mut pick = choose(&mut r, &q, v, 1);
    let second = response(&mut r, &pick, v, 2);
    assert!(
        second["type"] == "confirmOrigin"
            && second["topOrigin"] == q["context"]["topOrigin"]
            && second["frameOrigin"] == q["context"]["frameOrigin"]
            && second.get("fields").is_none()
    );
    pick["confirmationToken"] = second["confirmationToken"].clone();
    assert!(response(&mut r, &pick, v, 3)["fields"]["password"] == "fixture password");
    pick = choose(&mut r, &q, v, 4);
    pick["confirmationToken"] = second["confirmationToken"].clone();
    assert!(response(&mut r, &pick, v, 4)["code"] == "denied");
    q["context"]["topOrigin"] = json!("http://other.example.org");
    q["context"]["frameOrigin"] = q["context"]["topOrigin"].clone();
    assert!(
        response(&mut r, &q, v, 5)["items"]
            .as_array()
            .unwrap()
            .is_empty()
    );
    r.clear();
    q["context"]["frameOrigin"] = json!(SITE);
    assert!(response(&mut r, &q, v, 5)["code"] == "denied");
}

#[test]
fn grants_bind_document_request_field_intent_and_committed_generation() {
    let db = database();
    let v = open(&db);
    let mut r = Client::default();
    let q = query("username");
    for (field, value) in [
        ("tabId", json!(99)),
        ("frameId", json!(3)),
        ("topDocumentId", json!("other")),
        ("documentId", json!("other")),
        ("frameOrigin", json!("https://other.example.org")),
        ("topOrigin", json!("https://other.example.org")),
    ] {
        let mut pick = choose(&mut r, &q, v, 1);
        pick["context"][field] = value;
        assert!(response(&mut r, &pick, v, 2)["code"] == "denied");
    }
    for (field, value) in [
        ("requestId", OTHER),
        ("intent", "copyTotp"),
        ("fieldSet", "usernamePassword"),
        ("entryToken", OTHER),
    ] {
        r.clear();
        let mut pick = choose(&mut r, &q, v, 1);
        pick[field] = json!(value);
        assert!(response(&mut r, &pick, v, 2)["code"] == "denied");
    }
    for stale in [
        Vault::Open {
            epoch: 4,
            generation: 17,
            library: "test library",
            database: &db,
        },
        Vault::Open {
            epoch: 3,
            generation: 18,
            library: "test library",
            database: &db,
        },
        Vault::Open {
            epoch: 3,
            generation: 17,
            library: "different library",
            database: &db,
        },
        locked(),
        Vault::Unavailable,
    ] {
        let pick = choose(&mut r, &q, v, 1);
        assert!(response(&mut r, &pick, stale, 2)["code"] == "denied");
        assert!(response(&mut r, &pick, v, 2)["code"] == "denied");
    }
    let pick = choose(&mut r, &q, v, 1);
    assert!(response(&mut r, &pick, v, 60_001)["code"] == "denied");
}

#[test]
fn relay_suggests_a_fresh_grant_in_same_frame_across_documents_only() {
    let db = database();
    let v = open(&db);
    let mut r = Client::default();
    let pick = choose(&mut r, &query("username"), v, 1);
    let released = response(&mut r, &pick, v, 2);
    let mut q = query("password");
    q["requestId"] = json!(OTHER);
    q["relayRef"] = released["relayRef"].clone();
    q["context"]["documentId"] = json!("next document");
    let reply = response(&mut r, &q, v, 3);
    assert!(
        reply["relayEntryToken"] == reply["items"][0]["entryToken"]
            && reply["relayEntryToken"] != pick["entryToken"]
    );
    let mut forged = release(&q, &reply["items"][0]);
    forged["entryToken"] = q["relayRef"].clone();
    assert!(response(&mut r, &forged, v, 4)["code"] == "denied");
    q["context"]["tabId"] = json!(2);
    assert!(response(&mut r, &q, v, 5).get("relayEntryToken").is_none());
    q["context"]["tabId"] = json!(10);
    q["requestId"] = json!(REQUEST);
    assert!(
        response(&mut r, &q, v, 60_002)
            .get("relayEntryToken")
            .is_none()
    );
}

#[test]
fn unlock_resumes_selected_library_once_and_requires_explicit_choice() {
    let db = database();
    let v = open(&db);
    let mut r = Client::default();
    let q = query("password");
    let unlock = json!({"type":"unlock","requestId":REQUEST,"context":ctx()});
    assert!(response(&mut r, &q, locked(), 1)["type"] == "locked");
    assert!(matches!(r.resume(v, 2), Action::Silent));
    assert!(matches!(
        send(&mut r, &unlock, locked(), 3),
        Action::ActivateWindow
    ));
    let items = body(r.resume(v, 4));
    assert!(items["type"] == "candidates" && items.get("fields").is_none());
    assert!(matches!(r.resume(v, 5), Action::Silent));
    assert!(response(&mut r, &release(&q, &items["items"][0]), v, 6)["type"] == "released");
    for (target, now) in [
        (
            Vault::Open {
                epoch: 3,
                generation: 17,
                library: "other",
                database: &db,
            },
            2,
        ),
        (
            Vault::Open {
                epoch: 4,
                generation: 17,
                library: "test library",
                database: &db,
            },
            2,
        ),
        (v, 60_001),
    ] {
        assert!(response(&mut r, &q, locked(), 1)["type"] == "locked");
        assert!(matches!(
            send(&mut r, &unlock, locked(), 1),
            Action::ActivateWindow
        ));
        assert!(body(r.resume(target, now))["code"] == "denied");
    }
    response(&mut r, &q, locked(), 1);
    send(&mut r, &unlock, locked(), 1);
    assert!(matches!(
        send(
            &mut r,
            &json!({"type":"cancel","requestId":REQUEST}),
            locked(),
            2
        ),
        Action::Silent
    ));
    assert!(matches!(r.resume(v, 2), Action::Silent));
}

#[test]
fn totp_fill_offer_can_downgrade_to_copy_totp_but_copy_totp_cannot_escalate_to_fill() {
    let db = database();
    let v = open(&db);
    let mut r = Client::default();
    let q = query("totp");
    let mut pick = choose(&mut r, &q, v, 1);
    pick["intent"] = json!("copyTotp");
    let Action::CopyTotp { operation, .. } = send(&mut r, &pick, v, 2) else {
        panic!("TOTP fill permission must allow clipboard-only release");
    };
    assert!(body(r.copy_result(&operation, true, v, 2))["type"] == "copied");
    assert!(response(&mut r, &pick, v, 3)["code"] == "denied");

    let mut q = query("totp");
    q["intent"] = json!("copyTotp");
    let mut pick = choose(&mut r, &q, v, 4);
    pick["intent"] = json!("fill");
    assert!(response(&mut r, &pick, v, 5)["code"] == "denied");

    let mut q = query("totp");
    q["context"]["topOrigin"] = json!("https://other.example.org");
    q["context"]["frameOrigin"] = q["context"]["topOrigin"].clone();
    q["search"] = json!("fixture user");
    let mut pick = choose(&mut r, &q, v, 6);
    pick["intent"] = json!("copyTotp");
    let challenge = response(&mut r, &pick, v, 7);
    assert!(challenge["type"] == "confirmOrigin" && challenge.get("fields").is_none());
    pick["confirmationToken"] = challenge["confirmationToken"].clone();
    let Action::CopyTotp { operation, .. } = send(&mut r, &pick, v, 8) else {
        panic!("confirmed downgrade must remain clipboard-only");
    };
    assert!(body(r.copy_result(&operation, true, locked(), 9))["code"] == "denied");

    let mut pick = choose(&mut r, &q, v, 10);
    pick["intent"] = json!("copyTotp");
    let challenge = response(&mut r, &pick, v, 11);
    pick["confirmationToken"] = challenge["confirmationToken"].clone();
    pick["intent"] = json!("fill");
    assert!(response(&mut r, &pick, v, 12)["code"] == "denied");
}

#[test]
fn copy_receipt_requires_live_snapshot_and_unique_clipboard_operation() {
    let db = database();
    let v = open(&db);
    let mut r = Client::default();
    let mut q = query("totp");
    q["intent"] = json!("copyTotp");
    let start = |r: &mut Client| {
        let pick = choose(r, &q, v, 1);
        let Action::CopyTotp { operation, code } = send(r, &pick, v, 59_999) else {
            panic!("expected clipboard operation");
        };
        assert!(code.as_str() == "94287082");
        operation
    };
    let old = start(&mut r);
    send(
        &mut r,
        &json!({"type":"cancel","requestId":REQUEST}),
        v,
        59_999,
    );
    let current = start(&mut r);
    assert!(matches!(
        r.copy_result(&old, true, v, 59_999),
        Action::Silent
    ));
    assert!(body(r.copy_result(&current, true, v, 59_999))["type"] == "copied");
    let op = start(&mut r);
    assert!(body(r.copy_result(&op, false, v, 59_999))["code"] == "unavailable");
    let op = start(&mut r);
    assert!(body(r.copy_result(&op, true, locked(), 59_999))["code"] == "denied");
}

#[test]
fn malformed_or_unnegotiated_commands_cannot_release_fields() {
    let db = database();
    let v = open(&db);
    let mut r = Client::default();
    let mut q = query("username");
    q["draft"] = json!({"password":"synthetic uncommitted field"});
    assert!(response(&mut r, &q, v, 1)["code"] == "denied");
    for (set, capabilities) in [("totp", 3), ("password", 2)] {
        assert!(
            body(r.handle(
                &serde_json::to_vec(&query(set)).unwrap(),
                v,
                1,
                capabilities
            ))["code"]
                == "unsupported"
        );
    }
    let pick = choose(&mut r, &query("totp"), v, 1);
    for caps in [1, 3, 4, 5] {
        assert!(
            body(r.handle(&serde_json::to_vec(&pick).unwrap(), v, 2, caps))["code"]
                == "unsupported"
        );
    }
    assert!(body(r.handle(&serde_json::to_vec(&pick).unwrap(), v, 2, 6))["type"] == "released");
}

#[test]
fn later_grants_and_changed_entry_ancestry_cannot_revive_an_offer() {
    let mut db = database();
    let mut r = Client::default();
    let pick = choose(&mut r, &query("username"), open(&db), 1000);
    assert!(response(&mut r, &pick, open(&db), 999)["code"] == "denied");
    let pick = choose(&mut r, &query("username"), open(&db), 1000);
    let id = db.iter_all_entries().next().unwrap().id();
    let bin = db.root_mut().add_group().id();
    db.meta.recyclebin_uuid = Some(bin.uuid());
    db.entry_mut(id).unwrap().move_to(bin).unwrap();
    assert!(response(&mut r, &pick, open(&db), 1001)["code"] == "denied");
}

#[test]
fn escaped_fields_respect_wire_budget_without_partial_credentials() {
    let mut db = database();
    let id = db.iter_all_entries().next().unwrap().id();
    db.entry_mut(id)
        .unwrap()
        .set_protected(fields::PASSWORD, "\u{0}".repeat(12_000));
    let mut r = Client::default();
    let pick = choose(&mut r, &query("password"), open(&db), 1);
    let result = response(&mut r, &pick, open(&db), 2);
    assert!(result["code"] == "unavailable" && result.get("fields").is_none());
    assert!(response(&mut r, &pick, open(&db), 2)["code"] == "denied");
    let mut root = db.root_mut();
    for _ in 0..100 {
        let mut entry = root.add_entry();
        entry.set_unprotected(fields::URL, SITE);
        entry.set_unprotected(fields::TITLE, "\u{0}".repeat(SUMMARY_CHARS));
        entry.set_unprotected(fields::USERNAME, "\u{0}".repeat(SUMMARY_CHARS));
    }
    let Action::Reply(packet) = send(&mut r, &query("username"), open(&db), 3) else {
        panic!("expected candidates");
    };
    assert!(packet.len() <= MAX_PLAINTEXT);
    let parsed: Value = serde_json::from_slice(&packet).unwrap();
    assert!(parsed["type"] == "candidates");
    let list = parsed["items"].as_array().unwrap();
    assert!((41..100).contains(&list.len()));
}

#[test]
fn one_core_unlock_slot_is_shared_and_released_by_cancel_disconnect_expiry_and_lock() {
    let mut slot = UnlockSlot::default();
    let mut a = Requests::default();
    let mut b = Requests::default();
    let query = serde_json::to_vec(&query("username")).unwrap();
    let unlock =
        serde_json::to_vec(&json!({"type":"unlock","requestId":REQUEST,"context":ctx()})).unwrap();
    let start = |r: &mut Requests, slot: &mut UnlockSlot, now: u64| {
        body(r.handle(&query, locked(), now, 7, slot))
    };
    assert!(start(&mut a, &mut slot, 1)["type"] == "locked");
    assert!(start(&mut b, &mut slot, 1)["code"] == "busy");
    let cancel = serde_json::to_vec(&json!({"type":"cancel","requestId":REQUEST})).unwrap();
    assert!(matches!(
        a.handle(&cancel, locked(), 2, 7, &mut slot),
        Action::Silent
    ));
    assert!(start(&mut b, &mut slot, 2)["type"] == "locked");
    drop(b);
    assert!(start(&mut a, &mut slot, 2)["type"] == "locked");
    assert!(matches!(
        a.handle(&unlock, locked(), 2, 7, &mut slot),
        Action::ActivateWindow
    ));
    let mut b = Requests::default();
    assert!(start(&mut b, &mut slot, 60_002)["type"] == "locked");
    let db = database();
    assert!(body(a.resume(open(&db), 3))["code"] == "denied");
    assert!(matches!(
        b.handle(&unlock, locked(), 60_002, 7, &mut slot),
        Action::ActivateWindow
    ));
    let new_epoch = Vault::Locked {
        epoch: 4,
        library: "test library",
    };
    assert!(body(a.handle(&query, new_epoch, 60_002, 7, &mut slot))["type"] == "locked");
    assert!(body(b.resume(open(&db), 60_003))["code"] == "denied");
    assert!(matches!(
        a.handle(&unlock, new_epoch, 60_003, 7, &mut slot),
        Action::ActivateWindow
    ));
    slot = UnlockSlot::default();
    let same_library = Vault::Open {
        epoch: 4,
        generation: 18,
        library: "test library",
        database: &db,
    };
    assert!(body(a.resume(same_library, 60_004))["code"] == "denied");
    assert!(body(b.handle(&query, new_epoch, 60_004, 7, &mut slot))["type"] == "locked");
}

#[test]
fn relay_places_a_selected_domain_candidate_above_exact_host_candidates() {
    let mut db = database();
    let mut root = db.root_mut();
    let mut domain = root.add_entry();
    domain.set_unprotected(fields::URL, "https://mail.example.com");
    domain.set_unprotected(fields::USERNAME, "synthetic domain account");
    domain.set_protected(fields::PASSWORD, "synthetic domain password");
    let v = open(&db);
    let mut r = Client::default();
    let q = query("username");
    let initial = response(&mut r, &q, v, 1);
    assert!(
        initial["items"][0]["matchLevel"] == "host" && initial["items"][1]["matchLevel"] == "site"
    );
    let result = response(&mut r, &release(&q, &initial["items"][1]), v, 2);
    let mut next = query("password");
    next["requestId"] = json!(OTHER);
    next["context"]["documentId"] = json!("next synthetic document");
    next["relayRef"] = result["relayRef"].clone();
    let ranked = response(&mut r, &next, v, 3);
    assert!(
        ranked["items"][0]["matchLevel"] == "site"
            && ranked["items"][0]["entryToken"] == ranked["relayEntryToken"]
    );
    assert!(ranked["items"][1]["matchLevel"] == "host");
}

#[test]
fn empty_fields_cannot_offer_an_entry_for_the_requested_form() {
    let mut db = database();
    let id = db.iter_all_entries().next().unwrap().id();
    db.entry_mut(id)
        .unwrap()
        .set_unprotected(fields::USERNAME, "");
    db.entry_mut(id)
        .unwrap()
        .set_protected(fields::PASSWORD, " ");
    let mut r = Client::default();
    for set in ["username", "usernamePassword"] {
        r.clear();
        assert!(
            response(&mut r, &query(set), open(&db), 1)["items"]
                .as_array()
                .unwrap()
                .is_empty()
        );
    }
    r.clear();
    let pick = choose(&mut r, &query("password"), open(&db), 1);
    assert!(response(&mut r, &pick, open(&db), 2)["fields"]["password"] == " ");
    db.entry_mut(id)
        .unwrap()
        .set_protected(fields::PASSWORD, "");
    assert!(
        response(&mut r, &query("password"), open(&db), 2)["items"]
            .as_array()
            .unwrap()
            .is_empty()
    );
}

#[test]
fn injected_clock_expires_requests_without_wall_advance_and_survives_clear() {
    use std::sync::atomic::{AtomicU64, Ordering};

    struct FakeClock(AtomicU64);
    impl crate::Clock for FakeClock {
        fn wall_ms(&self) -> u64 {
            self.0.load(Ordering::SeqCst)
        }
        fn monotonic_ms(&self) -> u64 {
            self.0.load(Ordering::SeqCst)
        }
    }

    let db = database();
    let clock = Arc::new(FakeClock(AtomicU64::new(500)));
    let mut r = Client {
        requests: Requests::with_clock(clock.clone()),
        slot: UnlockSlot::default(),
    };
    let pick = choose(&mut r, &query("password"), open(&db), 1_000);
    clock.0.fetch_add(LIFETIME_MS, Ordering::SeqCst);
    assert_eq!(response(&mut r, &pick, open(&db), 1_001)["code"], "denied");

    r.clear();
    let pick = choose(&mut r, &query("password"), open(&db), 2_000);
    clock.0.fetch_add(LIFETIME_MS, Ordering::SeqCst);
    assert_eq!(response(&mut r, &pick, open(&db), 2_001)["code"], "denied");
}

#[test]
fn right_sized_ipc_packet_avoids_full_frame_preallocation_while_enforcing_wire_limit() {
    let db = database();
    let mut r = Client::default();

    let Action::Reply(locked_pkt) = send(&mut r, &query("username"), locked(), 1) else {
        panic!("expected locked reply");
    };
    assert!(locked_pkt.buffer_capacity() < 1024);

    let mut r = Client::default();
    let Action::Reply(cand_pkt) = send(&mut r, &query("usernamePassword"), open(&db), 1) else {
        panic!("expected candidates reply");
    };
    assert!(cand_pkt.buffer_capacity() < 2048);

    let parsed: Value = serde_json::from_slice(&cand_pkt).unwrap();
    let pick = release(&query("usernamePassword"), &parsed["items"][0]);
    let Action::Reply(rel_pkt) = send(&mut r, &pick, open(&db), 2) else {
        panic!("expected released reply");
    };
    assert!(rel_pkt.buffer_capacity() < 2048);
    assert!(rel_pkt.len() <= MAX_PLAINTEXT);
}
