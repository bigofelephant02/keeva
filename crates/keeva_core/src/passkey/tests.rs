use std::time::Instant;

use base64::{Engine, engine::general_purpose::URL_SAFE_NO_PAD};
use keepass::{
    Database, DatabaseKey,
    config::{DatabaseVersion, KdfConfig},
    db::fields,
};
use p256::{
    PublicKey,
    ecdsa::{DerSignature, VerifyingKey, signature::Verifier},
    pkcs8::DecodePublicKey,
};
use serde_json::{Value, json};
use sha2::{Digest, Sha256};

use super::*;
use crate::passkey::{
    cbor::{CborValue, encode_cbor, encode_es256_cose_key, encode_none_attestation_object},
    crypto::{
        FLAGS_ASSERT, FLAGS_CREATE, android_apk_origin, generate_p256_keypair,
        resolve_caller_origin, validate_rp_id, validate_rp_id_for_browser_origin,
    },
};

fn sample_browser_caller() -> PasskeyCallerOrigin {
    resolve_caller_origin(
        Some("com.android.chrome"),
        Some("https://login.example.com"),
        None,
    )
    .expect("valid browser caller")
}

fn sample_android_caller() -> PasskeyCallerOrigin {
    resolve_caller_origin(Some("com.example.wallet"), None, Some([0x22; 32]))
        .expect("valid native Android caller")
}

fn sample_create_json(rp_id: &str, user_name: &str) -> String {
    json!({
        "rp": { "id": rp_id, "name": "Example" },
        "user": {
            "id": URL_SAFE_NO_PAD.encode([0x11u8; 16]),
            "name": user_name,
            "displayName": "Alice Example"
        },
        "challenge": URL_SAFE_NO_PAD.encode([0x5au8; 32]),
        "pubKeyCredParams": [
            { "type": "public-key", "alg": -7 },
            { "type": "public-key", "alg": -257 }
        ],
        "extensions": { "credProps": true }
    })
    .to_string()
}

fn sample_assert_json(rp_id: &str, allow_ids: &[&str]) -> String {
    let allow: Vec<Value> = allow_ids
        .iter()
        .map(|id| json!({ "type": "public-key", "id": id }))
        .collect();
    json!({
        "rpId": rp_id,
        "challenge": URL_SAFE_NO_PAD.encode([0x7bu8; 32]),
        "allowCredentials": allow
    })
    .to_string()
}

#[test]
fn cbor_encodes_canonical_cose_key_and_none_attestation() {
    let x = [0x11u8; 32];
    let y = [0x22u8; 32];
    let cose = encode_es256_cose_key(&x, &y);
    // 1 byte map(5) + (1:2) 2 + (3:-7) 2 + (-1:1) 2 + (-2:bstr32) 35 + (-3:bstr32) 35 = 77 bytes.
    assert_eq!(cose.len(), 77);
    assert_eq!(
        &cose[..8],
        &[0xa5, 0x01, 0x02, 0x03, 0x26, 0x20, 0x01, 0x21]
    );
    assert_eq!(&cose[8..10], &[0x58, 0x20]);
    assert_eq!(&cose[10..42], &x);
    assert_eq!(&cose[42..45], &[0x22, 0x58, 0x20]);
    assert_eq!(&cose[45..77], &y);

    // Map key sorting: major 0 before major 1; shorter text key before longer text key.
    let unsorted = encode_cbor(&CborValue::Map(vec![
        (
            CborValue::Text("authData".into()),
            CborValue::Bytes(vec![1, 2]),
        ),
        (
            CborValue::Text("attStmt".into()),
            CborValue::Map(Vec::new()),
        ),
        (
            CborValue::Text("fmt".into()),
            CborValue::Text("none".into()),
        ),
    ]));
    assert_eq!(unsorted, encode_none_attestation_object(&[1, 2]));
    // First key in map(3) must be "fmt" (0x63 "fmt").
    assert_eq!(unsorted[0], 0xa3);
    assert_eq!(&unsorted[1..5], b"\x63fmt");
}

#[test]
fn rp_id_and_origin_validation_enforce_psl_and_apk_hash_rules() {
    assert_eq!(validate_rp_id("Example.COM.").unwrap(), "example.com");
    assert_eq!(validate_rp_id("localhost").unwrap(), "localhost");
    assert_eq!(
        validate_rp_id("com").err(),
        Some(PasskeyError::RpIdMismatch)
    );
    assert_eq!(
        validate_rp_id("co.uk").err(),
        Some(PasskeyError::RpIdMismatch)
    );
    assert_eq!(
        validate_rp_id("https://example.com").err(),
        Some(PasskeyError::RpIdMismatch)
    );
    assert_eq!(
        validate_rp_id("127.0.0.1").err(),
        Some(PasskeyError::RpIdMismatch)
    );

    assert!(validate_rp_id_for_browser_origin("example.com", "login.example.com").is_ok());
    assert!(validate_rp_id_for_browser_origin("login.example.com", "login.example.com").is_ok());
    assert_eq!(
        validate_rp_id_for_browser_origin("evil.com", "login.example.com").err(),
        Some(PasskeyError::RpIdMismatch)
    );
    assert_eq!(
        validate_rp_id_for_browser_origin("ample.com", "example.com").err(),
        Some(PasskeyError::RpIdMismatch)
    );

    let cert_hash = [0xabu8; 32];
    let origin = android_apk_origin(&cert_hash);
    assert_eq!(
        origin,
        format!("android:apk-key-hash:{}", URL_SAFE_NO_PAD.encode(cert_hash))
    );
}

#[test]
fn create_and_sign_roundtrip_for_both_provider_client_data_and_browser_hash() {
    let browser = sample_browser_caller();
    let create_opts = parse_create_options(
        &sample_create_json("example.com", "alice@example.com"),
        &browser,
    )
    .expect("valid create options");
    let (record, reg_json) =
        create_passkey_artifact(&create_opts, &browser, None).expect("create artifact");
    let reg: Value = serde_json::from_str(&reg_json).expect("valid registration json");
    assert_eq!(reg["type"], "public-key");
    assert_eq!(reg["id"], record.credential_id_b64);
    assert_eq!(reg["rawId"], record.credential_id_b64);
    assert_eq!(reg["authenticatorAttachment"], "platform");
    assert_eq!(reg["response"]["publicKeyAlgorithm"], -7);
    assert_eq!(reg["response"]["transports"], json!(["internal", "hybrid"]));
    assert_eq!(reg["clientExtensionResults"]["credProps"]["rk"], true);

    let spki = URL_SAFE_NO_PAD
        .decode(reg["response"]["publicKey"].as_str().unwrap())
        .unwrap();
    let pub_key = PublicKey::from_public_key_der(&spki).expect("valid SPKI P-256 key");
    let verifying_key = VerifyingKey::from(pub_key);

    let auth_create = URL_SAFE_NO_PAD
        .decode(reg["response"]["authenticatorData"].as_str().unwrap())
        .unwrap();
    assert_eq!(
        &auth_create[..32],
        Sha256::digest(b"example.com").as_slice()
    );
    assert_eq!(auth_create[32], FLAGS_CREATE);

    // 1. Assertion with provider-built clientDataJSON (native Android app)
    let android = sample_android_caller();
    let assert_opts = parse_assert_options(
        &sample_assert_json("example.com", &[record.credential_id_b64.as_str()]),
        &android,
    )
    .expect("valid assert options");
    let auth_json =
        sign_passkey_assertion(&record, &assert_opts, &android, None).expect("sign assertion");
    let assertion: Value = serde_json::from_str(&auth_json).expect("valid assertion json");
    let cd_bytes = URL_SAFE_NO_PAD
        .decode(assertion["response"]["clientDataJSON"].as_str().unwrap())
        .unwrap();
    let cd_parsed: Value = serde_json::from_slice(&cd_bytes).unwrap();
    assert_eq!(cd_parsed["type"], "webauthn.get");
    assert_eq!(cd_parsed["origin"], android.origin_str());
    assert_eq!(cd_parsed["androidPackageName"], "com.example.wallet");
    let auth_data = URL_SAFE_NO_PAD
        .decode(assertion["response"]["authenticatorData"].as_str().unwrap())
        .unwrap();
    assert_eq!(auth_data.len(), 37);
    assert_eq!(auth_data[32], FLAGS_ASSERT);
    let sig_bytes = URL_SAFE_NO_PAD
        .decode(assertion["response"]["signature"].as_str().unwrap())
        .unwrap();
    let sig = DerSignature::from_bytes(&sig_bytes).expect("valid DER signature");
    let mut signed_msg = auth_data.clone();
    signed_msg.extend_from_slice(&Sha256::digest(&cd_bytes));
    verifying_key
        .verify(&signed_msg, &sig)
        .expect("signature verifies against SPKI key");

    // 2. Assertion and registration with browser-supplied clientDataHash (Chromium contract)
    let supplied_hash: [u8; 32] = Sha256::digest(
        b"{\"type\":\"webauthn.get\",\"challenge\":\"x\",\"origin\":\"https://login.example.com\"}",
    )
    .into();
    let (_, browser_reg_json) =
        create_passkey_artifact(&create_opts, &browser, Some(supplied_hash))
            .expect("browser hash create");
    let browser_reg: Value = serde_json::from_str(&browser_reg_json).unwrap();
    assert_eq!(browser_reg["response"]["clientDataJSON"], "");

    let browser_assert_opts =
        parse_assert_options(&sample_assert_json("example.com", &[]), &browser).unwrap();
    let browser_auth_json =
        sign_passkey_assertion(&record, &browser_assert_opts, &browser, Some(supplied_hash))
            .expect("browser hash assert");
    let browser_assertion: Value = serde_json::from_str(&browser_auth_json).unwrap();
    assert_eq!(browser_assertion["response"]["clientDataJSON"], "");
    let b_auth_data = URL_SAFE_NO_PAD
        .decode(
            browser_assertion["response"]["authenticatorData"]
                .as_str()
                .unwrap(),
        )
        .unwrap();
    let b_sig_bytes = URL_SAFE_NO_PAD
        .decode(browser_assertion["response"]["signature"].as_str().unwrap())
        .unwrap();
    let b_sig = DerSignature::from_bytes(&b_sig_bytes).expect("valid DER signature");
    let mut b_signed_msg = b_auth_data;
    b_signed_msg.extend_from_slice(&supplied_hash);
    verifying_key
        .verify(&b_signed_msg, &b_sig)
        .expect("browser clientDataHash signature verifies");
}

#[test]
fn unsupported_algorithm_and_exclude_credentials_and_debug_redaction() {
    let browser = sample_browser_caller();
    let rs256_only = json!({
        "rp": { "id": "example.com", "name": "Example" },
        "user": { "id": URL_SAFE_NO_PAD.encode([1u8; 16]), "name": "alice" },
        "challenge": URL_SAFE_NO_PAD.encode([2u8; 32]),
        "pubKeyCredParams": [{ "type": "public-key", "alg": -257 }]
    })
    .to_string();
    assert_eq!(
        parse_create_options(&rs256_only, &browser).err(),
        Some(PasskeyError::UnsupportedAlgorithm)
    );

    let keypair = generate_p256_keypair().unwrap();
    let record = PasskeyRecord {
        credential_id: vec![9u8; 32],
        credential_id_b64: URL_SAFE_NO_PAD.encode([9u8; 32]),
        rp_id: "example.com".into(),
        user_handle: vec![8u8; 16],
        user_handle_b64: URL_SAFE_NO_PAD.encode([8u8; 16]),
        username: "secret-alice-sentinel".into(),
        user_display_name: Some("Secret Alice".into()),
        private_key_pem: keypair.private_key_pem,
    };
    let debug_record = format!("{record:?}");
    let debug_summary = format!("{:?}", record.summary());
    assert!(!debug_record.contains("BEGIN PRIVATE KEY"));
    assert!(!debug_record.contains("secret-alice-sentinel"));
    assert!(!debug_summary.contains("secret-alice-sentinel"));

    let mut db = Database::new();
    {
        let mut root = db.root_mut();
        let mut entry = root.add_entry();
        entry.set_unprotected(fields::TITLE, "Example");
        write_record(&mut entry, &record);
    }
    assert!(has_excluded_credential(
        &db,
        "example.com",
        &[vec![9u8; 32]]
    ));
    assert!(!has_excluded_credential(
        &db,
        "example.com",
        &[vec![7u8; 32]]
    ));
}

#[test]
fn kdbx_40_and_41_roundtrip_keeps_private_key_protected_and_isolated() {
    let browser = sample_browser_caller();
    let opts = parse_create_options(
        &sample_create_json("example.com", "alice@example.com"),
        &browser,
    )
    .unwrap();
    let (record, _) = create_passkey_artifact(&opts, &browser, None).unwrap();

    for version in [DatabaseVersion::KDB4(0), DatabaseVersion::KDB4(1)] {
        let mut db = Database::new();
        db.config.version = version;
        db.config.kdf_config = KdfConfig::Aes { rounds: 10 };
        let entry_id = {
            let mut root = db.root_mut();
            let mut entry = root.add_entry();
            entry.set_unprotected(fields::TITLE, "Example Login");
            entry.set_unprotected(fields::USERNAME, "alice@example.com");
            write_record(&mut entry, &record);
            entry.id()
        };
        let mut bytes = Vec::new();
        db.save(&mut bytes, DatabaseKey::new().with_password("synthetic-pw"))
            .unwrap();

        let reloaded = Database::open(
            &mut bytes.as_slice(),
            DatabaseKey::new().with_password("synthetic-pw"),
        )
        .unwrap();
        let entry = reloaded.entry(entry_id).unwrap();
        assert!(entry.fields[FIELD_PRIVATE_KEY_PEM].is_protected());
        assert!(!entry.fields[FIELD_CREDENTIAL_ID].is_protected());
        assert!(!entry.fields[FIELD_RELYING_PARTY].is_protected());

        let detail = crate::view::entry_detail(&entry);
        assert!(detail.fields.iter().all(|f| !is_passkey_field(&f.key)));
        assert_eq!(detail.passkey.as_ref(), Some(&record.summary()));
        assert_eq!(
            crate::view::field_text(&entry, FIELD_PRIVATE_KEY_PEM).err(),
            Some(crate::OpenError::NoSuchItem)
        );

        let restored = read_record(&entry).unwrap().unwrap();
        assert_eq!(restored.credential_id, record.credential_id);
        assert_eq!(
            restored.private_key_pem.as_str(),
            record.private_key_pem.as_str()
        );
    }
}

#[test]
fn draft_preserves_passkey_on_normal_edit_and_removes_with_undo_redo() {
    use crate::draft::{Change, Target};
    use crate::{Core, Effect, FileIdentity, FileRead, Outcome};

    let browser = sample_browser_caller();
    let opts = parse_create_options(
        &sample_create_json("example.com", "alice@example.com"),
        &browser,
    )
    .unwrap();
    let (record, _) = create_passkey_artifact(&opts, &browser, None).unwrap();

    let mut db = Database::new();
    db.config.kdf_config = KdfConfig::Aes { rounds: 10 };
    let entry_id = {
        let mut root = db.root_mut();
        let mut entry = root.add_entry();
        entry.set_unprotected(fields::TITLE, "Original Title");
        entry.set_unprotected(fields::USERNAME, "alice@example.com");
        write_record(&mut entry, &record);
        entry.id()
    };
    let mut bytes = Vec::new();
    db.save(
        &mut bytes,
        DatabaseKey::new().with_password(crate::session::tests::PASSWORD),
    )
    .unwrap();

    let core = Core::new();
    let dir = tempfile::tempdir().unwrap();
    core.start(dir.path().into());
    crate::session::tests::unlock_fixture(
        &core,
        dir.path(),
        &bytes,
        crate::session::tests::PASSWORD,
        0,
    );
    let session = core.workspace_start(1).unwrap().session;
    let entry_ref = format!("{session}/{}", entry_id.uuid());
    let identity = FileIdentity {
        scope: "test".into(),
        value: "fixture".into(),
    };

    // 1. Normal field edit preserves all KPEX_PASSKEY_* fields losslessly.
    let draft = core
        .begin_draft(&session, Target::Existing(entry_ref.clone()))
        .unwrap();
    assert_eq!(draft.form.passkey(), Some(&record.summary()));
    let edited = core
        .update_draft(
            &session,
            &draft.revision,
            1,
            Change::SetValue {
                field: fields::TITLE.into(),
                value: crate::Zeroizing::new("Updated Title".into()),
                edit_group: None,
            },
        )
        .unwrap();
    assert_eq!(edited.form.passkey(), Some(&record.summary()));
    let reply = core.request_draft_save(&session, &edited.revision).unwrap();
    let read_token = reply
        .effects
        .into_iter()
        .find_map(|e| match e {
            Effect::ReadFile { token, .. } => Some(token),
            _ => None,
        })
        .unwrap();
    let reply = core.report(
        Outcome::FileRead {
            token: read_token,
            result: Ok(FileRead {
                bytes: crate::Zeroizing::new(bytes.clone()),
                identity: Some(identity.clone()),
                writable: Some(true),
            }),
        },
        0,
    );
    let (replace_token, candidate_bytes) = reply
        .effects
        .into_iter()
        .find_map(|e| match e {
            Effect::AtomicReplace { token, bytes, .. } => Some((token, bytes)),
            _ => None,
        })
        .unwrap();
    let decoded = Database::open(
        &mut candidate_bytes.as_slice(),
        DatabaseKey::new().with_password(crate::session::tests::PASSWORD),
    )
    .unwrap();
    let saved_entry = decoded.entry(entry_id).unwrap();
    assert_eq!(saved_entry.fields[fields::TITLE].get(), "Updated Title");
    assert!(saved_entry.fields[FIELD_PRIVATE_KEY_PEM].is_protected());
    assert_eq!(
        read_record(&saved_entry)
            .unwrap()
            .unwrap()
            .private_key_pem
            .as_str(),
        record.private_key_pem.as_str()
    );

    // Complete save so we can test RemovePasskey + undo/redo next.
    assert!(core.claim_effect(replace_token));
    let reply = core.report(
        Outcome::FileReplaced {
            token: replace_token,
            result: Ok(Some(identity.clone())),
        },
        0,
    );
    let readback_token = reply
        .effects
        .into_iter()
        .find_map(|e| match e {
            Effect::ReadFile { token, .. } => Some(token),
            _ => None,
        })
        .unwrap();
    let _ = core.report(
        Outcome::FileRead {
            token: readback_token,
            result: Ok(FileRead {
                bytes: candidate_bytes.clone(),
                identity: Some(identity.clone()),
                writable: Some(true),
            }),
        },
        0,
    );

    // 2. RemovePasskey marks dirty, Undo restores passkey & clears dirty, Redo removes again.
    let draft2 = core
        .begin_draft(&session, Target::Existing(entry_ref))
        .unwrap();
    let removed = core
        .update_draft(&session, &draft2.revision, 1, Change::RemovePasskey)
        .unwrap();
    assert!(removed.dirty);
    assert!(removed.form.passkey().is_none());
    let undone = core
        .update_draft(&session, &removed.revision, 2, Change::Undo)
        .unwrap();
    assert!(!undone.dirty);
    assert_eq!(undone.form.passkey(), Some(&record.summary()));
    let redone = core
        .update_draft(&session, &undone.revision, 3, Change::Redo)
        .unwrap();
    assert!(redone.dirty);
    assert!(redone.form.passkey().is_none());

    let reply = core.request_draft_save(&session, &redone.revision).unwrap();
    let read_token = reply
        .effects
        .into_iter()
        .find_map(|e| match e {
            Effect::ReadFile { token, .. } => Some(token),
            _ => None,
        })
        .unwrap();
    let reply = core.report(
        Outcome::FileRead {
            token: read_token,
            result: Ok(FileRead {
                bytes: candidate_bytes,
                identity: Some(identity),
                writable: Some(true),
            }),
        },
        0,
    );
    let removed_bytes = reply
        .effects
        .into_iter()
        .find_map(|e| match e {
            Effect::AtomicReplace { bytes, .. } => Some(bytes),
            _ => None,
        })
        .unwrap();
    let final_db = Database::open(
        &mut removed_bytes.as_slice(),
        DatabaseKey::new().with_password(crate::session::tests::PASSWORD),
    )
    .unwrap();
    let final_entry = final_db.entry(entry_id).unwrap();
    assert!(read_summary(&final_entry).is_none());
    assert!(final_entry.fields.keys().all(|k| !is_passkey_field(k)));
    // Previous passkey preserved in KDBX entry history.
    let history = final_entry.history.as_ref().expect("entry history present");
    assert!(
        history
            .get_entries()
            .last()
            .is_some_and(|prev| prev.fields.contains_key(FIELD_PRIVATE_KEY_PEM))
    );
}

#[test]
fn bench_1000_entries_query_and_sign() {
    let browser = sample_browser_caller();
    let opts = parse_create_options(
        &sample_create_json("example.com", "target@example.com"),
        &browser,
    )
    .unwrap();
    let (target_record, _) = create_passkey_artifact(&opts, &browser, None).unwrap();

    let mut db = Database::new();
    {
        let mut root = db.root_mut();
        for idx in 0..999usize {
            let mut entry = root.add_entry();
            entry.set_unprotected(fields::TITLE, format!("Synthetic Entry {idx}"));
            entry.set_unprotected(fields::USERNAME, format!("user{idx}@other.invalid"));
            if idx % 2 == 0 {
                entry.set_unprotected(
                    FIELD_CREDENTIAL_ID,
                    URL_SAFE_NO_PAD.encode(idx.to_be_bytes()),
                );
                entry.set_protected(FIELD_PRIVATE_KEY_PEM, "synthetic-non-target-pem");
                entry.set_unprotected(FIELD_RELYING_PARTY, format!("site{idx}.example.org"));
                entry.set_unprotected(FIELD_USER_HANDLE, URL_SAFE_NO_PAD.encode(idx.to_le_bytes()));
                entry.set_unprotected(FIELD_USERNAME, format!("user{idx}@site{idx}.example.org"));
            }
        }
        let mut target = root.add_entry();
        target.set_unprotected(fields::TITLE, "Target Passkey");
        write_record(&mut target, &target_record);
    }

    let assert_opts =
        parse_assert_options(&sample_assert_json("example.com", &[]), &browser).unwrap();
    let mut samples_us = Vec::with_capacity(60);
    for _ in 0..60 {
        let start = Instant::now();
        let found =
            find_matching_credentials(&db, &assert_opts.rp_id, &assert_opts.allow_credential_ids);
        assert_eq!(found.len(), 1);
        let entry = db.entry(found[0].entry_id).unwrap();
        let rec = read_record(&entry).unwrap().unwrap();
        let signed = sign_passkey_assertion(&rec, &assert_opts, &browser, None).unwrap();
        assert!(signed.contains("\"signature\""));
        samples_us.push(start.elapsed().as_micros());
    }
    samples_us.sort_unstable();
    let p95_us = samples_us[(samples_us.len() * 95) / 100];
    // Release profile target is strictly P95 < 15ms; debug profile still completes fast.
    if !cfg!(debug_assertions) {
        assert!(
            p95_us < 15_000,
            "1000-entry passkey query+sign P95 {}us exceeded 15000us budget",
            p95_us
        );
    }
}
