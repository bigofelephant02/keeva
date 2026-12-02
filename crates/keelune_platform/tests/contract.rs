use keelune_platform::CAPABILITIES;

#[test]
fn contract_uses_bounded_reads_instead_of_transferring_descriptors() {
    assert!(CAPABILITIES.contains(&"readFile"));
    assert!(!CAPABILITIES.contains(&"openFd"));
}

#[path = "support/fake.rs"]
mod fake;

use fake::FakePlatform;
use keelune_platform::{
    BANNED_WORDS, Effect, FileError, FileRead, KeychainError, KeychainPolicy, Outcome, Platform,
    drive_effects, execute_effect,
};
use std::collections::BTreeSet;
use zeroize::Zeroizing;

#[test]
fn capability_inventory_matches_effects() {
    use Effect::*;
    let token = 0;
    let reference = String::new();
    let account = String::new();
    let effects = [
        PickOpenFile {
            token,
            extensions: vec![],
        },
        PickSaveFile {
            token,
            suggested_name: String::new(),
            extensions: vec![],
        },
        CreateReference {
            token,
            handle: String::new(),
        },
        ReleaseReference {
            reference: reference.clone(),
        },
        DiscardHandle {
            handle: String::new(),
        },
        ReadFile {
            token,
            reference: reference.clone(),
            max_bytes: 0,
        },
        AtomicReplace {
            token,
            reference: reference.clone(),
            bytes: Zeroizing::default(),
        },
        WriteNewFile {
            token,
            grant: String::new(),
            bytes: Zeroizing::default(),
        },
        DiscardSaveGrant {
            grant: String::new(),
        },
        KeychainPut {
            token,
            account: account.clone(),
            policy: KeychainPolicy::BiometryCurrentSet,
            bytes: Zeroizing::default(),
        },
        KeychainGet {
            token,
            account: account.clone(),
            prompt: String::new(),
        },
        KeychainDelete { token, account },
        KeychainList { token },
        BiometricCapability { token },
        ClipboardWrite {
            token,
            text: Zeroizing::default(),
            concealed: true,
        },
        ClipboardClearIfToken {
            clipboard_token: String::new(),
        },
        OpenUrl {
            token,
            url: String::new(),
        },
        RevealInFileManager { reference },
        SetMenuItems { items: vec![] },
        RequestApplicationTermination,
    ];
    let declared: BTreeSet<_> = CAPABILITIES.iter().copied().collect();
    assert_eq!(declared.len(), CAPABILITIES.len());
    for name in &declared {
        let lower = name.to_ascii_lowercase();
        assert!(BANNED_WORDS.iter().all(|word| !lower.contains(word)));
    }
    let dispatched: BTreeSet<_> = effects
        .iter()
        .map(|e| e.capability_name().unwrap())
        .collect();
    assert_eq!(dispatched.len(), effects.len());
    assert_eq!(
        dispatched,
        declared
            .into_iter()
            .filter(|name| *name != "applicationSupportDirectory")
            .collect()
    );
    assert_eq!(WakeAt { at_ms: 0 }.capability_name(), None);
}

#[test]
fn native_and_flutter_channel_methods_match_the_capability_inventory() {
    let swift = include_str!("../../../app/macos/Runner/MainFlutterWindow.swift");
    let dart = include_str!("../../../app/lib/platform/platform_channel.dart");
    let (_, handler) = swift.split_once("switch call.method {").unwrap();
    let (handler, _) = handler.split_once("default:").unwrap();
    let native_calls: BTreeSet<_> = handler
        .lines()
        .filter_map(|line| line.trim_start().strip_prefix("case \""))
        .map(|line| line.split_once('"').unwrap().0)
        .collect();
    let flutter_calls: BTreeSet<_> = ["invokeMethod<", "invokeMapMethod<", "invokeListMethod<"]
        .into_iter()
        .flat_map(|name| dart.match_indices(name))
        .map(|(index, _)| {
            let (_, args) = dart[index..].split_once('(').unwrap();
            let literal = args
                .trim_start()
                .strip_prefix('\'')
                .expect("literal channel method");
            literal.split_once('\'').unwrap().0
        })
        .collect();
    // UI-only window ports accompany the Rust effect inventory.
    let expected: BTreeSet<_> = CAPABILITIES
        .iter()
        .copied()
        .chain(["openWindow", "closeWindow", "stateChanged"])
        .collect();
    assert_eq!(native_calls, expected);
    assert_eq!(flutter_calls, expected);
    for callback in [
        "requestClose",
        "windowWillClose",
        "applicationWillTerminate",
    ] {
        assert!(!flutter_calls.contains(callback));
    }
}

fn run_platform_contract(platform: &mut impl Platform) {
    let f = platform.pick_open_file(&[]).unwrap().unwrap();
    let original = platform.read_file(&f.reference, 3).unwrap();
    assert_eq!(original.bytes.as_slice(), b"old");
    assert_eq!(original.writable, Some(true));
    assert_eq!(
        platform.read_file(&f.reference, 2),
        Err(FileError::TooLarge)
    );
    let new_identity = platform.atomic_replace(&f.reference, b"new").unwrap();
    assert_ne!(new_identity, original.identity);
    let readback = platform.read_file(&f.reference, 3).unwrap();
    assert_eq!(readback.bytes.as_slice(), b"new");
    assert_eq!(readback.identity, new_identity);
    platform.release_reference(&f.reference);
    assert_eq!(
        platform.read_file(&f.reference, 3),
        Err(FileError::InvalidReference)
    );
    assert_eq!(
        platform.atomic_replace(&f.reference, b"old"),
        Err(FileError::InvalidReference)
    );

    platform
        .keychain_put("fixture", b"test", KeychainPolicy::BiometryCurrentSet)
        .unwrap();
    assert_eq!(platform.keychain_list().unwrap(), ["fixture"]);
    assert_eq!(
        platform
            .keychain_get("fixture", "Synthetic prompt")
            .unwrap()
            .as_slice(),
        b"test"
    );
    platform.keychain_delete("fixture").unwrap();
    assert_eq!(
        platform.keychain_get("fixture", "Synthetic prompt"),
        Err(KeychainError::NotFound)
    );

    let previous = platform.clipboard_write("synthetic one", true).unwrap();
    let current = platform.clipboard_write("synthetic two", true).unwrap();
    assert!(!platform.clipboard_clear_if_token(&previous));
    assert!(platform.clipboard_clear_if_token(&current));
    assert!(!platform.clipboard_clear_if_token(&current));
}

#[test]
fn in_memory_adapter_satisfies_shared_contract() {
    let mut platform = FakePlatform::default();
    platform.add_file("/case/existing", b"old", true);
    platform.next_open = Some("/case/existing".into());
    run_platform_contract(&mut platform);
}

#[test]
fn readonly_reference_remains_readable_and_unchanged() {
    let mut platform = FakePlatform::default();
    platform.add_file("/case/readonly", b"old", false);
    let handle = platform.drop_handle("/case/readonly");
    let reference = platform.create_reference(&handle).unwrap().reference;
    let before = platform.read_file(&reference, 3).unwrap();
    assert_eq!(before.writable, Some(false));
    assert_eq!(
        platform.atomic_replace(&reference, b"new"),
        Err(FileError::PermissionDenied)
    );
    assert_eq!(platform.read_file(&reference, 3).unwrap(), before);
}

fn save_grant(platform: &mut FakePlatform, path: &str) -> String {
    platform.next_save = Some(path.into());
    platform
        .pick_save_file("suggestion", &[])
        .unwrap()
        .unwrap()
        .token
}

#[test]
fn new_file_only_appears_on_exclusive_write() {
    let mut platform = FakePlatform::default();
    let grant = save_grant(&mut platform, "/case/new");
    let handle = platform.drop_handle("/case/new");
    assert_eq!(platform.create_reference(&handle), Err(FileError::NotFound));
    let created = platform.write_new_file(&grant, b"new").unwrap();
    let contents = platform.read_file(&created.reference, 3).unwrap();
    assert_eq!(contents.bytes.as_slice(), b"new");
    assert_eq!(contents.identity, created.identity);
    assert!(platform.write_new_file(&grant, b"bad").is_err());
    let competing_grant = save_grant(&mut platform, "/case/competing");
    platform.add_file("/case/competing", b"old", true);
    assert_eq!(
        platform.write_new_file(&competing_grant, b"bad"),
        Err(FileError::AlreadyExists)
    );
    let discarded = save_grant(&mut platform, "/case/discarded");
    platform.discard_save_grant(&discarded);
    assert!(platform.write_new_file(&discarded, b"bad").is_err());
}

#[test]
fn uncertain_receipt_can_follow_an_effective_write() {
    let mut platform = FakePlatform::default();
    platform.add_file("/case/replaced", b"old", true);
    let handle = platform.drop_handle("/case/replaced");
    let reference = platform.create_reference(&handle).unwrap().reference;
    platform.write_uncertain = true;
    let (receipt, wake) = execute_effect(
        &mut platform,
        Effect::AtomicReplace {
            token: 5,
            reference: reference.clone(),
            bytes: Zeroizing::new(b"new".to_vec()),
        },
    );
    assert_eq!(wake, None);
    assert_eq!(
        receipt,
        Some(Outcome::FileReplaced {
            token: 5,
            result: Err(FileError::OutcomeUncertain)
        })
    );
    assert_eq!(
        platform.read_file(&reference, 3).unwrap().bytes.as_slice(),
        b"new"
    );

    let grant = save_grant(&mut platform, "/case/new");
    platform.write_uncertain = true;
    assert_eq!(
        platform.write_new_file(&grant, b"new"),
        Err(FileError::OutcomeUncertain)
    );
    assert!(platform.write_new_file(&grant, b"bad").is_err());
    let handle = platform.drop_handle("/case/new");
    let reference = platform.create_reference(&handle).unwrap().reference;
    assert_eq!(
        platform.read_file(&reference, 3).unwrap().bytes.as_slice(),
        b"new"
    );
}

#[test]
fn drop_handles_reject_directories_and_are_single_use() {
    let mut platform = FakePlatform::default();
    platform.add_directory("/case/dir");
    let directory = platform.drop_handle("/case/dir");
    assert_eq!(
        platform.create_reference(&directory),
        Err(FileError::PermissionDenied)
    );
    platform.add_file("/case/file", b"x", true);
    let handle = platform.drop_handle("/case/file");
    platform.discard_handle(&handle);
    assert!(platform.create_reference(&handle).is_err());
}

#[test]
fn biometric_change_invalidates_material_and_allows_reenrollment() {
    let mut platform = FakePlatform::default();
    let policy = KeychainPolicy::BiometryCurrentSet;
    platform.keychain_put("fixture", b"old", policy).unwrap();
    platform.change_biometry();
    assert_eq!(
        platform.keychain_get("fixture", "Synthetic prompt"),
        Err(KeychainError::NotFound)
    );
    assert_eq!(platform.last_prompt.as_deref(), Some("Synthetic prompt"));
    platform.keychain_put("fixture", b"new", policy).unwrap();
    assert_eq!(
        platform
            .keychain_get("fixture", "Synthetic prompt")
            .unwrap()
            .as_slice(),
        b"new"
    );
}

#[test]
fn clipboard_concealment_and_external_open_are_forwarded() {
    let mut platform = FakePlatform::default();
    let (outcome, _) = execute_effect(
        &mut platform,
        Effect::ClipboardWrite {
            token: 5,
            text: Zeroizing::new("synthetic text".into()),
            concealed: true,
        },
    );
    assert!(matches!(
        outcome,
        Some(Outcome::ClipboardWritten {
            token: 5,
            clipboard_token: Some(_)
        })
    ));
    assert_eq!(platform.clipboard(), Some(("synthetic text", true)));
    for url in ["http://example.invalid", "https://example.invalid"] {
        assert!(platform.open_url(url));
    }
    for url in ["file:///example", "smb://example.invalid/share"] {
        assert!(!platform.open_url(url));
    }
}

#[test]
fn effects_from_receipts_join_end_of_fifo_queue() {
    let mut platform = FakePlatform::default();
    let request = |token| Effect::OpenUrl {
        token,
        url: "https://example.invalid".into(),
    };
    let (order, wake) = drive_effects(&mut platform, vec![request(1), request(2)], |result| {
        let Outcome::UrlOpened {
            token,
            opened: true,
        } = result
        else {
            panic!("unexpected receipt")
        };
        let next = match token {
            1 => vec![request(3), request(4)],
            2 => vec![request(5), Effect::WakeAt { at_ms: 90 }],
            3 => vec![request(6)],
            _ => vec![],
        };
        (next, vec![token])
    });
    assert_eq!(order, [1, 2, 3, 4, 5, 6]);
    assert_eq!(wake, Some(90));
}

#[test]
fn debug_output_omits_secret_buffers() {
    let sentinel = "synthetic-sensitive-sentinel";
    let bytes = Zeroizing::new(sentinel.as_bytes().to_vec());
    let numbers = format!("{:?}", bytes.as_slice());
    let effect = Effect::ClipboardWrite {
        token: 0,
        text: Zeroizing::new(sentinel.into()),
        concealed: true,
    };
    let put = Effect::KeychainPut {
        token: 0,
        account: "fixture".into(),
        policy: KeychainPolicy::BiometryCurrentSet,
        bytes: bytes.clone(),
    };
    let receipt = Outcome::KeychainRead {
        token: 0,
        result: Ok(bytes.clone()),
    };
    let file = FileRead {
        bytes,
        identity: None,
        writable: None,
    };
    for text in [
        format!("{effect:?}"),
        format!("{put:?}"),
        format!("{receipt:?}"),
        format!("{file:?}"),
    ] {
        assert!(!text.contains(sentinel));
        assert!(!text.contains(&numbers));
    }
}
