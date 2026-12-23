use keeva_platform::CAPABILITIES;

#[test]
fn contract_uses_bounded_reads_instead_of_transferring_descriptors() {
    assert!(CAPABILITIES.contains(&"readFile"));
    assert!(!CAPABILITIES.contains(&"openFd"));
}

#[path = "support/fake.rs"]
mod fake;

use fake::{FakePlatform, FileFailure, KeychainFailure};
use keeva_platform::{
    BANNED_WORDS, ClipboardClearResult, CloseScope, Effect, EffectClass, FileError, FileRead,
    ImageReadError, KeychainError, KeychainPolicy, KeychainPromptKind, Outcome, Platform,
    PlatformFailure, SystemErrorDetail, SystemErrorDomain, WebAuthError, drive_effects,
    execute_effect,
};
use std::collections::BTreeSet;
use zeroize::Zeroizing;

#[test]
fn web_auth_forwards_parameters_and_returns_the_callback_with_the_token() {
    let platform = FakePlatform::default();
    let auth_url = "https://synthetic.invalid/auth?state=synthetic-state";
    let callback = "keeva-test://callback?code=synthetic-code";
    platform.set_next_web_auth(Ok(callback.into()));
    platform.inject_raw_system_error("NSCocoaErrorDomain", 22);
    let effect = Effect::OpenWebAuth {
        token: u64::MAX,
        auth_url: Zeroizing::new(auth_url.into()),
        callback_scheme: "keeva-test".into(),
    };
    assert!(CAPABILITIES.contains(&"openWebAuth"));
    assert_eq!(effect.capability_name(), Some("openWebAuth"));
    assert_eq!(effect.execution_class(), EffectClass::InteractiveUi);
    let (outcome, wake) = execute_effect(&platform, effect);
    assert_eq!(wake, None);
    let (outcome, detail) = outcome.unwrap().into_parts();
    assert_eq!(detail, None);
    let Outcome::WebAuthOpened { token, result } = outcome else {
        panic!("expected web authorization receipt");
    };
    assert_eq!(token, u64::MAX);
    assert!(result.is_ok_and(|received| received.as_str() == callback));
    assert!(
        platform
            .web_auth_requests()
            .iter()
            .any(|(url, scheme)| url == auth_url && scheme == "keeva-test")
    );
}

#[test]
fn web_auth_preserves_each_failure_kind_token_and_whitelisted_detail() {
    for (token, error) in [
        (0, WebAuthError::Cancelled),
        (73, WebAuthError::Unsupported),
        (u64::MAX, WebAuthError::Failed),
    ] {
        for (domain, detail) in [
            (
                "NSCocoaErrorDomain",
                Some(SystemErrorDetail::new(SystemErrorDomain::Cocoa, 22)),
            ),
            ("synthetic-untrusted-domain", None),
        ] {
            let platform = FakePlatform::default();
            platform.set_next_web_auth(Err(error));
            platform.inject_raw_system_error(domain, 22);
            let (receipt, wake) = execute_effect(
                &platform,
                Effect::OpenWebAuth {
                    token,
                    auth_url: Zeroizing::new("https://synthetic.invalid/auth".into()),
                    callback_scheme: "keeva-test".into(),
                },
            );
            assert_eq!(wake, None);
            let (receipt, received_detail) = receipt.unwrap().into_parts();
            assert_eq!(
                receipt,
                Outcome::WebAuthOpened {
                    token,
                    result: Err(error),
                }
            );
            assert_eq!(received_detail, detail);
        }
    }
    let platform = FakePlatform::default();
    let result = platform.open_web_auth("https://synthetic.invalid/auth", "keeva-test");
    assert_eq!(result, Err(PlatformFailure::new(WebAuthError::Unsupported)));
}

#[test]
fn web_auth_debug_omits_sensitive_payloads_in_both_formats() {
    let sentinel = "synthetic-web-auth-sensitive-sentinel";
    let effect = Effect::OpenWebAuth {
        token: 991122,
        auth_url: Zeroizing::new(sentinel.into()),
        callback_scheme: sentinel.into(),
    };
    let outcome = Outcome::WebAuthOpened {
        token: 991122,
        result: Ok(Zeroizing::new(sentinel.into())),
    };
    assert_eq!(format!("{effect:?}"), "Effect(\"openWebAuth\")");
    assert_eq!(
        format!("{effect:#?}")
            .chars()
            .filter(|c| !c.is_whitespace() && *c != ',')
            .collect::<String>(),
        "Effect(\"openWebAuth\")"
    );
    assert_eq!(format!("{outcome:?}"), "WebAuthOpened");
    assert_eq!(format!("{outcome:#?}"), "WebAuthOpened");
}

#[test]
fn status_and_window_effects_update_host_state() {
    let host = FakePlatform::default();
    let menu = keeva_platform::StatusItem {
        header: "Synthetic · Locked".into(),
        primary_reference: "ref-open".into(),
        actions: vec![
            keeva_platform::StatusItemAction {
                id: "openMain".into(),
                title: "Open".into(),
                enabled: true,
                reference: "ref-open".into(),
                separator_before: false,
            },
            keeva_platform::StatusItemAction {
                id: "quit".into(),
                title: "Quit".into(),
                enabled: false,
                reference: String::new(),
                separator_before: true,
            },
        ],
    };
    execute_effect(
        &host,
        Effect::SetStatusItem {
            item: Some(menu.clone()),
        },
    );
    execute_effect(&host, Effect::ActivateWindow);
    assert!(host.window_visible());
    execute_effect(&host, Effect::HideWindow);
    assert!(!host.window_visible());
    assert_eq!(host.status_item().as_ref(), Some(&menu));
    assert!(!host.termination_requested());
    execute_effect(&host, Effect::SetStatusItem { item: None });
    assert!(host.status_item().is_none());
    host.open_settings_window(Some("autofill"));
    assert_eq!(host.settings_opened(), vec![Some("autofill".into())]);
    host.close_secondary_windows();
    assert_eq!(host.secondary_closed(), 1);
}

#[test]
fn capability_inventory_matches_effects() {
    use Effect::*;
    let token = 0;
    let reference = String::new();
    let account = String::new();
    let native_effects = [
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
            interactive: false,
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
            token,
            clipboard_token: String::new(),
        },
        ClipboardReadImage {
            token,
            max_edge_px: 2048,
            max_bytes: 4_194_304,
        },
        CaptureScreenImage {
            token,
            display_id: None,
            exclude_self: true,
            max_edge_px: 3072,
            max_bytes: 8_388_608,
        },
        PickPhotoImage {
            token,
            max_edge_px: 4096,
            max_bytes: 10_485_760,
        },
        CaptureCameraImage {
            token,
            max_edge_px: 2560,
            max_bytes: 10_485_760,
        },
        OpenUrl {
            token,
            url: String::new(),
        },
        OpenWebAuth {
            token,
            auth_url: Zeroizing::default(),
            callback_scheme: String::new(),
        },
        RevealInFileManager { reference },
        SetStatusItem { item: None },
        ActivateWindow,
        HideWindow,
        RequestApplicationTermination,
    ];
    let declared: BTreeSet<_> = CAPABILITIES.iter().copied().collect();
    assert_eq!(declared.len(), CAPABILITIES.len());
    for name in &declared {
        let lower = name.to_ascii_lowercase();
        assert!(
            BANNED_WORDS.iter().all(|word| !lower.contains(word)),
            "capability `{name}` contains banned word"
        );
    }
    let dispatched: BTreeSet<_> = native_effects
        .iter()
        .map(|e| e.capability_name().unwrap())
        .collect();
    assert_eq!(dispatched.len(), native_effects.len());
    let non_effect_caps = [
        "applicationSupportDirectory",
        "openSettingsWindow",
        "closeSecondaryWindows",
    ];
    assert_eq!(
        dispatched,
        declared
            .into_iter()
            .filter(|name| !non_effect_caps.contains(name))
            .collect()
    );
    for runtime_owned in [
        WakeAt { at_ms: 0 },
        LocalIpcListen {
            token: 0,
            endpoint: String::new(),
        },
        LocalIpcStop {
            token: 0,
            endpoint: String::new(),
        },
        LocalIpcSend {
            token: 0,
            connection_id: String::new(),
            bytes: Zeroizing::default(),
        },
        LocalIpcClose {
            token: 0,
            connection_id: String::new(),
        },
    ] {
        assert_eq!(runtime_owned.capability_name(), None);
        assert_eq!(runtime_owned.execution_class(), EffectClass::RuntimeOwned);
    }
}

fn camel_to_snake(name: &str) -> String {
    let mut out = String::with_capacity(name.len() + 4);
    for (i, ch) in name.chars().enumerate() {
        if ch.is_ascii_uppercase() {
            if i > 0 {
                let prev = name.as_bytes()[i - 1];
                if prev.is_ascii_lowercase() || prev.is_ascii_digit() {
                    out.push('_');
                }
            }
            out.push(ch.to_ascii_lowercase());
        } else {
            out.push(ch);
        }
    }
    out
}

#[test]
fn c_abi_header_vtable_matches_capability_inventory() {
    let header = include_str!("../../keeva_facade/include/keeva_host.h");
    let (_, after_struct) = header
        .split_once("typedef struct KeevaPlatformVTable {")
        .expect("keeva_host.h missing KeevaPlatformVTable");
    let (body, _) = after_struct
        .split_once("} KeevaPlatformVTable;")
        .expect("keeva_host.h missing KeevaPlatformVTable closing brace");

    let mut callbacks = BTreeSet::new();
    for line in body.lines() {
        let trimmed = line.trim();
        if let Some(idx) = trimmed.find("(*") {
            let rest = &trimmed[idx + 2..];
            if let Some((name, _)) = rest.split_once(')') {
                let name = name.trim();
                callbacks.insert(name);
                let lower = name.to_ascii_lowercase();
                assert!(
                    BANNED_WORDS.iter().all(|word| !lower.contains(word)),
                    "KeevaPlatformVTable callback `{name}` contains banned word"
                );
            }
        }
    }
    for cap in CAPABILITIES {
        let snake = camel_to_snake(cap);
        assert!(
            callbacks.contains(snake.as_str()),
            "KeevaPlatformVTable missing callback `{snake}` for capability `{cap}`"
        );
    }
    for forbidden in [
        "local_ipc_listen",
        "local_ipc_stop",
        "local_ipc_send",
        "local_ipc_close",
    ] {
        assert!(
            !callbacks.contains(forbidden),
            "KeevaPlatformVTable must not contain Rust-owned `{forbidden}`"
        );
    }
}

fn extract_kotlin_when_methods(sources: &[(&str, &str)]) -> BTreeSet<String> {
    let mut methods = BTreeSet::new();
    for &(_path, source) in sources {
        for line in source.lines() {
            let trimmed = line.trim();
            if let Some(after_quote) = trimmed.strip_prefix('"')
                && let Some((name, rest)) = after_quote.split_once('"')
                && rest.trim_start().starts_with("->")
                && !name.is_empty()
                && !name.contains(' ')
            {
                methods.insert(name.to_owned());
            }
        }
    }
    methods
}

fn extract_dart_channel_methods(source: &str) -> BTreeSet<String> {
    let mut methods = BTreeSet::new();
    for marker in ["invokeMethod", "invokeMapMethod", "invokeListMethod"] {
        for (idx, _) in source.match_indices(marker) {
            let rest = &source[idx..];
            let Some((_, after_paren)) = rest.split_once('(') else {
                continue;
            };
            let trimmed = after_paren.trim_start();
            if let Some(after_q) = trimmed.strip_prefix('\'')
                && let Some((name, _)) = after_q.split_once('\'')
            {
                methods.insert(name.to_owned());
            }
        }
    }
    methods
}

fn extract_swift_case_methods(source: &str) -> BTreeSet<String> {
    let mut methods = BTreeSet::new();
    for line in source.lines() {
        let trimmed = line.trim();
        if let Some(rest) = trimmed.strip_prefix("case \"")
            && let Some((name, after)) = rest.split_once("\":")
            && after.trim().is_empty()
            && !name.is_empty()
        {
            methods.insert(name.to_owned());
        }
    }
    methods
}

fn extract_cpp_method_eq(source: &str) -> BTreeSet<String> {
    let mut methods = BTreeSet::new();
    for (idx, marker) in source.match_indices("method == \"") {
        let rest = &source[idx + marker.len()..];
        if let Some((name, _)) = rest.split_once('"')
            && !name.is_empty()
        {
            methods.insert(name.to_owned());
        }
    }
    methods
}

#[test]
fn ui_channel_methods_match_across_desktop_hosts_and_dart() {
    let dart = include_str!("../../../app/lib/platform/platform_channel.dart");
    let swift_win = include_str!("../../../app/macos/Runner/WindowChannelHandler.swift");
    let swift_plat = include_str!("../../../app/macos/Runner/PlatformChannel.swift");
    let win_cpp = include_str!("../../../app/windows/runner/platform_channel.cpp");
    let linux_cc = include_str!("../../../app/linux/runner/platform_channel.cc");

    assert!(dart.contains("MethodChannel('keeva/ui')"));
    assert!(dart.contains("EventChannel('keeva/ui/events')"));
    assert!(swift_plat.contains("\"keeva/ui\""));
    assert!(win_cpp.contains("\"keeva/ui\""));
    assert!(linux_cc.contains("\"keeva/ui\""));

    let expected: BTreeSet<String> = [
        "openWindow",
        "closeWindow",
        "activateWindow",
        "windowInsets",
        "startWindowDrag",
        "performTitlebarDoubleClick",
        "performWindowControl",
        "setSecureInputActive",
        "setMenuItems",
        "setWindowPresentation",
    ]
    .into_iter()
    .map(str::to_owned)
    .collect();

    assert_eq!(extract_dart_channel_methods(dart), expected);
    assert_eq!(extract_swift_case_methods(swift_win), expected);
    assert_eq!(extract_cpp_method_eq(win_cpp), expected);
    assert_eq!(extract_cpp_method_eq(linux_cc), expected);

    let android_dir = std::path::Path::new(env!("CARGO_MANIFEST_DIR"))
        .join("../../app/android/app/src/main/kotlin");
    for entry in walk_rs_kotlin_files(&android_dir) {
        let text = std::fs::read_to_string(&entry).unwrap();
        assert!(
            !text.contains("keeva/platform") && !text.contains("keeva/ui"),
            "Android host file {} must not register keeva/platform or keeva/ui",
            entry.display()
        );
    }
}

fn walk_rs_kotlin_files(dir: &std::path::Path) -> Vec<std::path::PathBuf> {
    let mut out = Vec::new();
    let Ok(entries) = std::fs::read_dir(dir) else {
        return out;
    };
    for entry in entries.flatten() {
        let path = entry.path();
        if path.is_dir() {
            out.extend(walk_rs_kotlin_files(&path));
        } else if path.extension().and_then(|e| e.to_str()) == Some("kt") {
            out.push(path);
        }
    }
    out
}

#[test]
fn android_system_fill_channel_methods_match_bidirectionally() {
    let kotlin = include_str!(
        "../../../app/android/app/src/main/kotlin/tech/taicheng/keeva/SystemFillBridge.kt"
    );
    let dart = include_str!("../../../app/lib/platform/android_fill_bridge.dart");

    assert!(kotlin.contains("const val CHANNEL = \"keeva/system_fill\""));
    assert!(dart.contains("MethodChannel('keeva/system_fill')"));

    let kotlin_calls = extract_kotlin_when_methods(&[("SystemFillBridge.kt", kotlin)]);
    let flutter_calls = extract_dart_channel_methods(dart);

    let expected: BTreeSet<String> = [
        "getSystemFillStatus",
        "openSystemFillSettings",
        "getPendingFillRequest",
        "completeFill",
        "cancelFill",
        "completePasskeyAssert",
        "completePasskeyCreate",
        "failPasskeyRequest",
    ]
    .into_iter()
    .map(str::to_owned)
    .collect();
    assert_eq!(kotlin_calls, expected);
    assert_eq!(flutter_calls, expected);

    let (_, complete_fill) = dart
        .split_once("Future<SystemFillCompletion> completeFill(")
        .unwrap();
    let (complete_fill, _) = complete_fill
        .split_once("Future<void> cancelFill()")
        .unwrap();
    for field in ["'password'", "'totp'"] {
        assert!(
            !complete_fill.contains(field),
            "completeFill must not send {field}"
        );
    }
}

fn run_platform_contract(platform: &dyn Platform) {
    let f = platform.pick_open_file(&[]).unwrap().unwrap();
    let original = platform.read_file(&f.reference, 3).unwrap();
    assert_eq!(original.bytes.as_slice(), b"old");
    assert_eq!(original.writable, Some(true));
    assert_eq!(
        platform.read_file(&f.reference, 2).unwrap_err().error,
        FileError::TooLarge
    );
    let new_identity = platform.atomic_replace(&f.reference, b"new").unwrap();
    assert_ne!(new_identity, original.identity);
    let readback = platform.read_file(&f.reference, 3).unwrap();
    assert_eq!(readback.bytes.as_slice(), b"new");
    assert_eq!(readback.identity, new_identity);
    platform.release_reference(&f.reference);
    assert_eq!(
        platform.read_file(&f.reference, 3).unwrap_err().error,
        FileError::InvalidReference
    );
    assert_eq!(
        platform
            .atomic_replace(&f.reference, b"old")
            .unwrap_err()
            .error,
        FileError::InvalidReference
    );

    platform
        .keychain_put(
            "fixture",
            b"test",
            KeychainPolicy::BiometryCurrentSet,
            Some(KeychainPromptKind::Enroll),
        )
        .unwrap();
    assert_eq!(platform.keychain_list().unwrap(), ["fixture"]);
    assert_eq!(
        platform
            .keychain_get("fixture", true, Some(KeychainPromptKind::Access))
            .unwrap()
            .as_slice(),
        b"test"
    );
    platform.keychain_delete("fixture").unwrap();
    assert_eq!(
        platform
            .keychain_get("fixture", true, Some(KeychainPromptKind::Access))
            .unwrap_err()
            .error,
        KeychainError::NotFound
    );

    let previous = platform.clipboard_write("synthetic one", true).unwrap();
    let current = platform.clipboard_write("synthetic two", true).unwrap();
    assert_eq!(
        platform.clipboard_clear_if_token(&previous).0,
        ClipboardClearResult::OwnerChanged
    );
    assert_eq!(
        platform.clipboard_clear_if_token(&current).0,
        ClipboardClearResult::Cleared
    );
    assert_eq!(
        platform.clipboard_clear_if_token(&current).0,
        ClipboardClearResult::OwnerChanged
    );
}

#[test]
fn clipboard_clear_reports_each_result_with_the_request_token() {
    let platform = FakePlatform::default();
    let owner = platform.clipboard_write("synthetic", true).unwrap();
    platform.set_fail_next_clipboard_clear(true);
    platform.inject_raw_system_error("Posix", 5);
    for (token, result) in [
        (21, ClipboardClearResult::Failed),
        (22, ClipboardClearResult::Cleared),
        (23, ClipboardClearResult::OwnerChanged),
    ] {
        let (receipt, _) = execute_effect(
            &platform,
            Effect::ClipboardClearIfToken {
                token,
                clipboard_token: owner.clone(),
            },
        );
        let (receipt, detail) = receipt.unwrap().into_parts();
        assert_eq!(receipt, Outcome::ClipboardCleared { token, result });
        assert_eq!(
            detail,
            (result == ClipboardClearResult::Failed)
                .then_some(SystemErrorDetail::new(SystemErrorDomain::Posix, 5))
        );
    }
}

#[test]
fn image_capabilities_have_the_exact_inventory_names() {
    for (effect, name) in [
        (
            Effect::ClipboardReadImage {
                token: 7,
                max_edge_px: 2048,
                max_bytes: 4_194_304,
            },
            "clipboardReadImage",
        ),
        (
            Effect::CaptureScreenImage {
                token: 8,
                display_id: Some(17),
                exclude_self: true,
                max_edge_px: 3072,
                max_bytes: 8_388_608,
            },
            "captureScreenImage",
        ),
        (
            Effect::PickPhotoImage {
                token: 9,
                max_edge_px: 4096,
                max_bytes: 10_485_760,
            },
            "pickPhotoImage",
        ),
        (
            Effect::CaptureCameraImage {
                token: 10,
                max_edge_px: 2560,
                max_bytes: 10_485_760,
            },
            "captureCameraImage",
        ),
    ] {
        assert!(CAPABILITIES.contains(&name));
        assert_eq!(effect.capability_name(), Some(name));
    }
}

#[test]
fn image_reads_return_bytes_and_tokens_without_changing_request_parameters() {
    let platform = FakePlatform::default();
    platform.set_next_clipboard_image(Ok(vec![0, 255, 7, 0]));
    let (outcome, wake) = execute_effect(
        &platform,
        Effect::ClipboardReadImage {
            token: u64::MAX,
            max_edge_px: 2048,
            max_bytes: 4_194_304,
        },
    );
    assert_eq!(wake, None);
    assert_eq!(
        outcome,
        Some(Outcome::ClipboardImageRead {
            token: u64::MAX,
            result: Ok(Zeroizing::new(vec![0, 255, 7, 0])),
        })
    );
    assert_eq!(platform.clipboard_image_requests(), [(2048, 4_194_304)]);

    for (token, display_id, exclude_self) in [(0, None, true), (42, Some(19), false)] {
        platform.set_next_screen_image(Ok(vec![13, 0, 250, 1]));
        let (outcome, wake) = execute_effect(
            &platform,
            Effect::CaptureScreenImage {
                token,
                display_id,
                exclude_self,
                max_edge_px: 3072,
                max_bytes: 8_388_608,
            },
        );
        assert_eq!(wake, None);
        assert_eq!(
            outcome,
            Some(Outcome::ScreenImageCaptured {
                token,
                result: Ok(Zeroizing::new(vec![13, 0, 250, 1])),
            })
        );
    }
    assert_eq!(
        platform.screen_image_requests(),
        [
            (None, true, 3072, 8_388_608),
            (Some(19), false, 3072, 8_388_608)
        ]
    );
}

fn image_receipt(platform: &FakePlatform, screen: bool, token: u64) -> Outcome {
    let effect = if screen {
        Effect::CaptureScreenImage {
            token,
            display_id: None,
            exclude_self: true,
            max_edge_px: 3072,
            max_bytes: 8_388_608,
        }
    } else {
        Effect::ClipboardReadImage {
            token,
            max_edge_px: 2048,
            max_bytes: 4_194_304,
        }
    };
    receipt(platform, effect)
}

#[test]
fn image_reads_preserve_each_failure_kind_and_the_request_token() {
    for error in [
        ImageReadError::Empty,
        ImageReadError::TooLarge,
        ImageReadError::PermissionDenied,
        ImageReadError::Cancelled,
        ImageReadError::Unavailable,
        ImageReadError::Unsupported,
        ImageReadError::Failed,
    ] {
        let platform = FakePlatform::default();
        platform.set_next_clipboard_image(Err(error));
        platform.set_next_screen_image(Err(error));
        assert_eq!(
            image_receipt(&platform, false, 91),
            Outcome::ClipboardImageRead {
                token: 91,
                result: Err(error),
            }
        );
        assert_eq!(
            image_receipt(&platform, true, 17),
            Outcome::ScreenImageCaptured {
                token: 17,
                result: Err(error),
            }
        );
    }
}

#[test]
fn image_receipts_attach_whitelisted_system_detail_only_to_failures() {
    for screen in [false, true] {
        let platform = FakePlatform::default();
        platform.set_next_clipboard_image(Err(ImageReadError::PermissionDenied));
        platform.set_next_screen_image(Err(ImageReadError::PermissionDenied));
        platform.inject_raw_system_error("NSPOSIXErrorDomain", 13);
        let (outcome, detail) = image_receipt(&platform, screen, 35).into_parts();
        assert_eq!(
            detail,
            Some(SystemErrorDetail::new(SystemErrorDomain::Posix, 13))
        );
        assert_eq!(
            outcome,
            if screen {
                Outcome::ScreenImageCaptured {
                    token: 35,
                    result: Err(ImageReadError::PermissionDenied),
                }
            } else {
                Outcome::ClipboardImageRead {
                    token: 35,
                    result: Err(ImageReadError::PermissionDenied),
                }
            }
        );

        platform.set_next_clipboard_image(Err(ImageReadError::Failed));
        platform.set_next_screen_image(Err(ImageReadError::Failed));
        platform.inject_raw_system_error("UntrustedImageDomain", 77777);
        assert_eq!(image_receipt(&platform, screen, 36).system_error(), None);

        platform.set_next_clipboard_image(Ok(vec![0, 255, 7]));
        platform.set_next_screen_image(Ok(vec![0, 255, 7]));
        platform.inject_raw_system_error("NSCocoaErrorDomain", 22);
        assert_eq!(image_receipt(&platform, screen, 37).system_error(), None);

        platform.set_next_clipboard_image(Err(ImageReadError::Failed));
        platform.set_next_screen_image(Err(ImageReadError::Failed));
        assert_eq!(image_receipt(&platform, screen, 38).system_error(), None);
    }
}

#[test]
fn in_memory_adapter_satisfies_shared_contract() {
    let platform = FakePlatform::default();
    platform.add_file("/case/existing", b"old", true);
    platform.set_next_open(Some("/case/existing"));
    run_platform_contract(&platform);
}

#[test]
fn readonly_reference_remains_readable_and_unchanged() {
    let platform = FakePlatform::default();
    platform.add_file("/case/readonly", b"old", false);
    let handle = platform.drop_handle("/case/readonly");
    let reference = platform.create_reference(&handle).unwrap().reference;
    let before = platform.read_file(&reference, 3).unwrap();
    assert_eq!(before.writable, Some(false));
    assert_eq!(
        platform
            .atomic_replace(&reference, b"new")
            .unwrap_err()
            .error,
        FileError::PermissionDenied
    );
    assert_eq!(platform.read_file(&reference, 3).unwrap(), before);
}

fn save_grant(platform: &FakePlatform, path: &str) -> String {
    platform.set_next_save(Some(path));
    platform
        .pick_save_file("suggestion", &[])
        .unwrap()
        .unwrap()
        .token
}

#[test]
fn new_file_only_appears_on_exclusive_write() {
    let platform = FakePlatform::default();
    let grant = save_grant(&platform, "/case/new");
    let handle = platform.drop_handle("/case/new");
    assert_eq!(
        platform.create_reference(&handle).unwrap_err().error,
        FileError::NotFound
    );
    let created = platform.write_new_file(&grant, b"new").unwrap();
    let contents = platform.read_file(&created.reference, 3).unwrap();
    assert_eq!(contents.bytes.as_slice(), b"new");
    assert_eq!(contents.identity, created.identity);
    assert!(platform.write_new_file(&grant, b"bad").is_err());
    let competing_grant = save_grant(&platform, "/case/competing");
    platform.add_file("/case/competing", b"old", true);
    assert_eq!(
        platform
            .write_new_file(&competing_grant, b"bad")
            .unwrap_err()
            .error,
        FileError::AlreadyExists
    );
    let discarded = save_grant(&platform, "/case/discarded");
    platform.discard_save_grant(&discarded);
    assert!(platform.write_new_file(&discarded, b"bad").is_err());
}

#[test]
fn uncertain_receipt_can_follow_an_effective_write() {
    let platform = FakePlatform::default();
    platform.add_file("/case/replaced", b"old", true);
    let handle = platform.drop_handle("/case/replaced");
    let reference = platform.create_reference(&handle).unwrap().reference;
    platform.set_write_uncertain(true);
    let (receipt, wake) = execute_effect(
        &platform,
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

    let grant = save_grant(&platform, "/case/new");
    platform.set_write_uncertain(true);
    assert_eq!(
        platform.write_new_file(&grant, b"new").unwrap_err().error,
        FileError::OutcomeUncertain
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
    let platform = FakePlatform::default();
    platform.add_directory("/case/dir");
    let directory = platform.drop_handle("/case/dir");
    assert_eq!(
        platform.create_reference(&directory).unwrap_err().error,
        FileError::PermissionDenied
    );
    platform.add_file("/case/file", b"x", true);
    let handle = platform.drop_handle("/case/file");
    platform.discard_handle(&handle);
    assert!(platform.create_reference(&handle).is_err());
}

fn receipt(host: &FakePlatform, effect: Effect) -> Outcome {
    let (outcome, wake) = execute_effect(host, effect);
    assert!(wake.is_none());
    outcome.expect("an atomic operation returns a receipt")
}

#[test]
fn runtime_owned_local_ipc_effects_return_unsupported_from_platform_dispatch() {
    let host = FakePlatform::default();
    assert_eq!(
        receipt(
            &host,
            Effect::LocalIpcListen {
                token: 1,
                endpoint: "ipc.sock".into()
            }
        ),
        Outcome::LocalIpcListening {
            token: 1,
            result: Err(FileError::Unsupported),
        }
    );
    assert_eq!(
        receipt(
            &host,
            Effect::LocalIpcSend {
                token: 2,
                connection_id: "c1".into(),
                bytes: vec![1, 2].into(),
            }
        ),
        Outcome::LocalIpcSent {
            token: 2,
            result: Err(FileError::Unsupported),
        }
    );
    assert_eq!(
        receipt(
            &host,
            Effect::LocalIpcClose {
                token: 3,
                connection_id: "c1".into(),
            }
        ),
        Outcome::LocalIpcClosed {
            token: 3,
            result: Err(FileError::Unsupported),
        }
    );
    assert_eq!(
        receipt(
            &host,
            Effect::LocalIpcStop {
                token: 4,
                endpoint: "ipc.sock".into(),
            }
        ),
        Outcome::LocalIpcStopped {
            token: 4,
            result: Err(FileError::Unsupported),
        }
    );
}

#[test]
fn biometric_change_invalidates_material_and_allows_reenrollment() {
    let platform = FakePlatform::default();
    let policy = KeychainPolicy::BiometryCurrentSet;
    let device = KeychainPolicy::WhenUnlockedThisDeviceOnly;
    let hello = KeychainPolicy::WindowsHello;
    assert_eq!(device.as_str(), "whenUnlockedThisDeviceOnly");
    assert_eq!(hello.as_str(), "windowsHello");
    assert_ne!(hello, policy);
    platform
        .keychain_put("device", b"one", device, None)
        .unwrap();
    platform
        .keychain_put("device", b"two", device, None)
        .unwrap();
    platform
        .keychain_put("fixture", b"old", policy, Some(KeychainPromptKind::Enroll))
        .unwrap();
    assert_eq!(platform.last_prompt(), Some(KeychainPromptKind::Enroll));
    platform.change_biometry();
    assert_eq!(
        platform
            .keychain_get("device", false, None)
            .unwrap()
            .as_slice(),
        b"two"
    );
    assert_eq!(
        platform
            .keychain_get("fixture", true, Some(KeychainPromptKind::Access))
            .unwrap_err()
            .error,
        KeychainError::NotFound
    );
    assert_eq!(platform.last_interactive(), Some(true));
    assert_eq!(platform.last_prompt(), Some(KeychainPromptKind::Access));
    platform
        .keychain_put("fixture", b"new", policy, Some(KeychainPromptKind::Enroll))
        .unwrap();
    assert_eq!(
        platform
            .keychain_get("fixture", true, Some(KeychainPromptKind::Access))
            .unwrap()
            .as_slice(),
        b"new"
    );
}

#[test]
fn clipboard_concealment_and_external_open_are_forwarded() {
    let platform = FakePlatform::default();
    let (outcome, _) = execute_effect(
        &platform,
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
    assert_eq!(
        platform.clipboard(),
        Some(("synthetic text".to_owned(), true))
    );
    for url in ["http://example.invalid", "https://example.invalid"] {
        assert!(platform.open_url(url));
    }
    for url in ["file:///example", "smb://example.invalid/share"] {
        assert!(!platform.open_url(url));
    }
}

#[test]
fn effects_from_receipts_join_end_of_fifo_queue() {
    let platform = FakePlatform::default();
    let request = |token| Effect::OpenUrl {
        token,
        url: "https://example.invalid".into(),
    };
    let (order, wake) = drive_effects(&platform, vec![request(1), request(2)], |result| {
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
fn drive_effects_tracks_minimum_wake_deadline() {
    let platform = FakePlatform::default();
    let (_, wake) = drive_effects::<(), _>(
        &platform,
        vec![
            Effect::WakeAt { at_ms: 500 },
            Effect::WakeAt { at_ms: 120 },
            Effect::WakeAt { at_ms: 300 },
        ],
        |_| (Vec::new(), Vec::new()),
    );
    assert_eq!(wake, Some(120));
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
    let ipc_event = keeva_platform::LocalIpcEvent::Message {
        connection_id: sentinel.into(),
        bytes: bytes.clone(),
    };
    let file = FileRead {
        bytes,
        identity: None,
        writable: None,
    };
    for text in [
        format!("{ipc_event:?}"),
        format!("{effect:?}"),
        format!("{put:?}"),
        format!("{receipt:?}"),
        format!("{file:?}"),
        format!(
            "{:?}",
            receipt.with_system_error(SystemErrorDetail::from_whitelisted("Posix", 13))
        ),
    ] {
        assert!(!text.contains(sentinel));
        assert!(!text.contains(&numbers));
    }
}

#[test]
fn execute_effect_attaches_only_whitelisted_system_error_on_failure() {
    let platform = FakePlatform::default();
    platform.inject_file_failure(FileError::Io, "NSPOSIXErrorDomain", 5);
    let (receipt, _) = execute_effect(
        &platform,
        Effect::ReadFile {
            token: 10,
            reference: "missing".into(),
            max_bytes: 64,
        },
    );
    let receipt = receipt.unwrap();
    assert_eq!(
        receipt.system_error(),
        Some(SystemErrorDetail::new(SystemErrorDomain::Posix, 5))
    );
    let (inner, detail) = receipt.into_parts();
    assert_eq!(
        detail,
        Some(SystemErrorDetail::new(SystemErrorDomain::Posix, 5))
    );
    assert_eq!(
        inner,
        Outcome::FileRead {
            token: 10,
            result: Err(FileError::Io),
        }
    );

    platform.inject_file_failure(FileError::Io, "UntrustedDomain", 77777);
    let (receipt, _) = execute_effect(
        &platform,
        Effect::ReadFile {
            token: 11,
            reference: "missing".into(),
            max_bytes: 64,
        },
    );
    assert_eq!(
        receipt,
        Some(Outcome::FileRead {
            token: 11,
            result: Err(FileError::Io),
        })
    );

    platform.inject_raw_system_error("Posix", 22);
    platform.set_next_open(Some("/missing.kdbx"));
    let (receipt, _) = execute_effect(
        &platform,
        Effect::PickOpenFile {
            token: 12,
            extensions: vec![],
        },
    );
    assert_eq!(
        receipt.unwrap().system_error(),
        Some(SystemErrorDetail::new(SystemErrorDomain::Posix, 22))
    );

    for (raw_domain, expected_domain, code) in [
        ("LAErrorDomain", SystemErrorDomain::LocalAuthentication, -2),
        ("android_biometric", SystemErrorDomain::AndroidBiometric, 7),
        ("android_keystore", SystemErrorDomain::AndroidKeystore, 4),
    ] {
        platform.inject_keychain_failure(KeychainError::Failed, raw_domain, code);
        let (receipt, _) = execute_effect(
            &platform,
            Effect::KeychainGet {
                token: 13,
                account: "fixture".into(),
                interactive: true,
            },
        );
        let receipt = receipt.unwrap();
        assert_eq!(
            receipt.system_error(),
            Some(SystemErrorDetail::new(expected_domain, code))
        );
    }
}

#[test]
fn system_error_whitelist_accepts_known_domains_and_discards_unknown() {
    for (raw, expected, canonical) in [
        ("cocoa", SystemErrorDomain::Cocoa, "cocoa"),
        ("NSCocoaErrorDomain", SystemErrorDomain::Cocoa, "cocoa"),
        ("posix", SystemErrorDomain::Posix, "posix"),
        ("NSPOSIXErrorDomain", SystemErrorDomain::Posix, "posix"),
        (
            "local_authentication",
            SystemErrorDomain::LocalAuthentication,
            "local_authentication",
        ),
        (
            "LAErrorDomain",
            SystemErrorDomain::LocalAuthentication,
            "local_authentication",
        ),
        ("os_status", SystemErrorDomain::OsStatus, "os_status"),
        (
            "NSOSStatusErrorDomain",
            SystemErrorDomain::OsStatus,
            "os_status",
        ),
        (
            "android_biometric",
            SystemErrorDomain::AndroidBiometric,
            "android_biometric",
        ),
        (
            "android_keystore",
            SystemErrorDomain::AndroidKeystore,
            "android_keystore",
        ),
        ("http", SystemErrorDomain::Http, "http"),
        ("tls", SystemErrorDomain::Tls, "tls"),
        ("win32", SystemErrorDomain::Win32, "win32"),
        ("h_result", SystemErrorDomain::HResult, "h_result"),
    ] {
        assert_eq!(SystemErrorDomain::parse(raw), Some(expected));
        assert_eq!(expected.as_str(), canonical);
        assert_eq!(
            SystemErrorDetail::from_whitelisted(raw, -25300),
            Some(SystemErrorDetail::new(expected, -25300))
        );
    }
    assert_eq!(SystemErrorDomain::parse("CustomDomain"), None);
    let file_fail = FileFailure::with_whitelisted(FileError::PermissionDenied, "Posix", 13);
    assert_eq!(
        file_fail.system,
        Some(SystemErrorDetail::new(SystemErrorDomain::Posix, 13))
    );
    let unknown_keychain =
        KeychainFailure::with_whitelisted(KeychainError::Failed, "UnknownDomain", -42);
    assert_eq!(unknown_keychain.system, None);
}

#[test]
fn close_scope_distinguishes_window_process_and_secondary_window() {
    let scopes = [
        (CloseScope::Window, "Window"),
        (CloseScope::Process, "Process"),
        (CloseScope::SecondaryWindow, "SecondaryWindow"),
    ];
    let distinct: BTreeSet<_> = scopes.iter().map(|(_, name)| *name).collect();
    assert_eq!(distinct.len(), scopes.len());
}
