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
    BANNED_WORDS, ClipboardClearResult, CloseScope, Effect, FileError, FileRead, ImageReadError,
    KeychainError, KeychainPolicy, Outcome, Platform, SystemErrorDetail, SystemErrorDomain,
    WebAuthError, drive_effects, execute_effect,
};
use std::collections::BTreeSet;
use zeroize::Zeroizing;

#[test]
fn web_auth_forwards_parameters_and_returns_the_callback_with_the_token() {
    let mut platform = FakePlatform::default();
    let auth_url = "https://synthetic.invalid/auth?state=synthetic-state";
    let callback = "keeva-test://callback?code=synthetic-code";
    platform.next_web_auth = Some(Ok(callback.into()));
    platform.inject_raw_system_error("NSCocoaErrorDomain", 22);
    let effect = Effect::OpenWebAuth {
        token: u64::MAX,
        auth_url: Zeroizing::new(auth_url.into()),
        callback_scheme: "keeva-test".into(),
    };
    assert!(CAPABILITIES.contains(&"openWebAuth"));
    assert_eq!(effect.capability_name(), Some("openWebAuth"));
    let (outcome, wake) = execute_effect(&mut platform, effect);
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
            .web_auth_requests
            .iter()
            .any(|(url, scheme)| { url == auth_url && scheme == "keeva-test" })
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
            let mut platform = FakePlatform::default();
            platform.next_web_auth = Some(Err(error));
            platform.inject_raw_system_error(domain, 22);
            let (receipt, wake) = execute_effect(
                &mut platform,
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
    let mut platform = FakePlatform::default();
    let result = platform.open_web_auth("https://synthetic.invalid/auth", "keeva-test");
    assert!(matches!(result, Err(WebAuthError::Unsupported)));
}

#[test]
fn web_auth_debug_omits_sensitive_payloads_in_both_formats() {
    let sentinel = "synthetic-web-auth-sensitive-sentinel";
    let effects = [(
        Effect::OpenWebAuth {
            token: 991122,
            auth_url: Zeroizing::new(sentinel.into()),
            callback_scheme: sentinel.into(),
        },
        "Effect(\"openWebAuth\")",
    )];
    let outcomes = [(
        Outcome::WebAuthOpened {
            token: 991122,
            result: Ok(Zeroizing::new(sentinel.into())),
        },
        "WebAuthOpened",
    )];
    for (effect, expected) in effects {
        assert!(format!("{effect:?}") == expected);
        assert!(
            format!("{effect:#?}")
                .chars()
                .filter(|c| !c.is_whitespace() && *c != ',')
                .collect::<String>()
                == expected
        );
    }
    for (outcome, expected) in outcomes {
        assert!(format!("{outcome:?}") == expected);
        assert!(format!("{outcome:#?}") == expected);
        let with_detail =
            outcome.with_system_error(Some(SystemErrorDetail::new(SystemErrorDomain::Posix, 13)));
        assert!(format!("{with_detail:?}") == expected);
        assert!(format!("{with_detail:#?}") == expected);
    }
}

#[test]
fn status_item_survives_window_visibility_changes_until_removed() {
    use keeva_platform::{StatusItem, StatusItemAction};
    let mut host = FakePlatform::default();
    let menu = StatusItem {
        header: "synthetic".into(),
        primary_reference: "synthetic-action-reference".into(),
        actions: vec![
            StatusItemAction {
                id: "action-1".into(),
                title: "Show".into(),
                enabled: true,
                reference: "synthetic-action-reference".into(),
                separator_before: false,
            },
            StatusItemAction {
                id: "action-2".into(),
                title: "Unavailable".into(),
                enabled: false,
                reference: String::new(),
                separator_before: true,
            },
        ],
    };
    execute_effect(
        &mut host,
        Effect::SetStatusItem {
            item: Some(menu.clone()),
        },
    );
    execute_effect(&mut host, Effect::ActivateWindow);
    assert!(host.window_visible);
    execute_effect(&mut host, Effect::HideWindow);
    assert!(!host.window_visible);
    assert_eq!(host.status_item.as_ref(), Some(&menu));
    assert!(!host.termination_requested);
    execute_effect(&mut host, Effect::SetStatusItem { item: None });
    assert!(host.status_item.is_none());
}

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
        LocalIpcListen {
            token,
            endpoint: String::new(),
        },
        LocalIpcStop {
            token,
            endpoint: String::new(),
        },
        LocalIpcSend {
            token,
            connection_id: String::new(),
            bytes: Zeroizing::default(),
        },
        LocalIpcClose {
            token,
            connection_id: String::new(),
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

/// Iterates characters outside double-quoted string literals.
fn for_each_unquoted_char<T>(
    text: &str,
    mut on_char: impl FnMut(usize, char) -> std::ops::ControlFlow<T>,
) -> Option<T> {
    let mut in_string = false;
    let mut escaped = false;
    for (idx, ch) in text.char_indices() {
        if in_string {
            if escaped {
                escaped = false;
            } else if ch == '\\' {
                escaped = true;
            } else if ch == '"' {
                in_string = false;
            }
            continue;
        }
        if ch == '"' {
            in_string = true;
            continue;
        }
        if let std::ops::ControlFlow::Break(found) = on_char(idx, ch) {
            return Some(found);
        }
    }
    None
}

/// Strips trailing `//` comments outside string literals.
fn strip_line_comment(line: &str) -> &str {
    for_each_unquoted_char(line, |idx, ch| {
        if ch == '/' && line[idx..].starts_with("//") {
            std::ops::ControlFlow::Break(idx)
        } else {
            std::ops::ControlFlow::Continue(())
        }
    })
    .map_or(line, |end| &line[..end])
}

/// Updates `brace_depth` for `{` and `}` outside string literals.
fn update_brace_depth(code: &str, brace_depth: &mut usize) {
    for_each_unquoted_char::<()>(code, |_, ch| {
        match ch {
            '{' => *brace_depth += 1,
            '}' => *brace_depth = brace_depth.saturating_sub(1),
            _ => {}
        }
        std::ops::ControlFlow::Continue(())
    });
}

/// Splits at the first `:` outside double-quoted string literals.
fn split_unquoted_colon(text: &str) -> Option<(&str, &str)> {
    for_each_unquoted_char(text, |idx, ch| {
        if ch == ':' {
            std::ops::ControlFlow::Break((&text[..idx], &text[idx + 1..]))
        } else {
            std::ops::ControlFlow::Continue(())
        }
    })
}

/// Extracts all double-quoted string literals from a case/when branch head.
fn extract_quoted_literals(head: &str) -> Vec<&str> {
    let mut out = Vec::new();
    let mut rest = head;
    while let Some((_, after_open)) = rest.split_once('"') {
        let (literal, after_close) = after_open.split_once('"').expect("closed string literal");
        out.push(literal);
        rest = after_close;
    }
    out
}

/// Parses each Swift `switch method {` block independently and forbids cross-file duplicates.
fn extract_swift_switch_methods<'a>(sources: &[(&str, &'a str)]) -> BTreeSet<&'a str> {
    let mut all_calls = BTreeSet::new();
    for &(path, source) in sources {
        let (_, after_switch) = source
            .split_once("switch method {")
            .unwrap_or_else(|| panic!("{path} missing `switch method {{` dispatch"));
        let mut brace_depth = 1usize;
        let mut in_case_header = false;
        let mut file_count = 0usize;
        for raw_line in after_switch.lines() {
            let code = strip_line_comment(raw_line);
            if brace_depth == 1 {
                let trimmed = code.trim();
                if !in_case_header && trimmed.starts_with("default:") {
                    break;
                }
                let header_slice = if in_case_header {
                    Some(trimmed)
                } else {
                    trimmed
                        .strip_prefix("case ")
                        .or_else(|| trimmed.strip_prefix("case\t"))
                        .inspect(|_| in_case_header = true)
                };
                if let Some(slice) = header_slice {
                    let part = match split_unquoted_colon(slice) {
                        Some((before, _)) => {
                            in_case_header = false;
                            before
                        }
                        None => slice,
                    };
                    for method_name in extract_quoted_literals(part) {
                        assert!(
                            all_calls.insert(method_name),
                            "duplicate macOS channel method {method_name} in {path}"
                        );
                        file_count += 1;
                    }
                }
            }
            update_brace_depth(code, &mut brace_depth);
            if brace_depth == 0 {
                break;
            }
        }
        assert!(
            file_count > 0,
            "{path} yielded no methods in `switch method`"
        );
    }
    all_calls
}

/// Parses each Kotlin `when (method) {` block independently and forbids cross-file duplicates.
fn extract_kotlin_when_methods<'a>(sources: &[(&str, &'a str)]) -> BTreeSet<&'a str> {
    let mut all_calls = BTreeSet::new();
    for &(path, source) in sources {
        let (_, after_when) = source
            .split_once("when (method) {")
            .unwrap_or_else(|| panic!("{path} missing `when (method) {{` dispatch"));
        let mut brace_depth = 1usize;
        let mut file_count = 0usize;
        for raw_line in after_when.lines() {
            let code = strip_line_comment(raw_line);
            if brace_depth == 1 {
                let trimmed = code.trim();
                if trimmed.starts_with("else ->") {
                    break;
                }
                let head = trimmed.split_once("->").map_or(trimmed, |(h, _)| h);
                for method_name in extract_quoted_literals(head) {
                    assert!(
                        all_calls.insert(method_name),
                        "duplicate Android channel method {method_name} in {path}"
                    );
                    file_count += 1;
                }
            }
            update_brace_depth(code, &mut brace_depth);
            if brace_depth == 0 {
                break;
            }
        }
        assert!(
            file_count > 0,
            "{path} yielded no methods in `when (method)`"
        );
    }
    all_calls
}

/// Parses top-level `if (method == "...")` / `} else if (method == "...")` branches inside DispatchMethod.
fn extract_cpp_channel_methods(source: &str) -> BTreeSet<&str> {
    let (_, after_dispatch) = source
        .split_once("void PlatformChannel::DispatchMethod(")
        .expect("platform_channel.cpp missing `void PlatformChannel::DispatchMethod(`");
    let (_, after_open) = after_dispatch
        .split_once('{')
        .expect("DispatchMethod missing opening brace");
    let mut brace_depth = 1usize;
    let mut in_block_comment = false;
    let mut expecting_method_literal = false;
    let mut all_calls = BTreeSet::new();
    for raw_line in after_open.lines() {
        let no_line_comment = strip_line_comment(raw_line);
        let cleaned = if in_block_comment {
            match no_line_comment.split_once("*/") {
                Some((_, after)) => {
                    in_block_comment = false;
                    after
                }
                None => "",
            }
        } else if let Some((before, rest)) = no_line_comment.split_once("/*") {
            if !rest.contains("*/") {
                in_block_comment = true;
            }
            before
        } else {
            no_line_comment
        };
        let trimmed = cleaned.trim();
        let branch_depth = if trimmed.starts_with('}') {
            brace_depth.saturating_sub(1)
        } else {
            brace_depth
        };
        if branch_depth == 1 || expecting_method_literal {
            let branch = trimmed.strip_prefix('}').unwrap_or(trimmed).trim_start();
            if branch_depth == 1
                && (branch.starts_with("if (method ==") || branch.starts_with("else if (method =="))
            {
                expecting_method_literal = true;
            }
            if expecting_method_literal {
                let slice = branch
                    .split_once("method ==")
                    .map_or(branch, |(_, rhs)| rhs);
                if let Some(method_name) = extract_quoted_literals(slice).into_iter().next() {
                    assert!(
                        all_calls.insert(method_name),
                        "duplicate Windows channel method {method_name}"
                    );
                    expecting_method_literal = false;
                }
            }
        }
        update_brace_depth(cleaned, &mut brace_depth);
        if brace_depth == 0 {
            break;
        }
    }
    assert!(
        !all_calls.is_empty(),
        "platform_channel.cpp yielded no methods in `DispatchMethod`"
    );
    all_calls
}

/// Extracts literal single-quoted method names invoked on a Flutter MethodChannel.
fn extract_dart_channel_methods(dart: &str) -> BTreeSet<&str> {
    [".invokeMethod", ".invokeMapMethod", ".invokeListMethod"]
        .into_iter()
        .flat_map(|name| dart.match_indices(name))
        .map(|(index, _)| {
            let (_, args) = dart[index..].split_once('(').unwrap();
            let (name, rest) = args
                .trim_start()
                .strip_prefix('\'')
                .expect("literal channel method")
                .split_once('\'')
                .unwrap();
            assert!(
                rest.trim_start().starts_with([',', ')']),
                "literal channel method"
            );
            name
        })
        .collect()
}

/// Verifies `effect_host.dart` handles every native system event name.
fn assert_effect_host_handles_system_events(events: &BTreeSet<&str>) {
    let effect_host = include_str!("../../../app/lib/host/effect_host.dart");
    let (_, switch_body) = effect_host
        .split_once("void _onSystemEvent(String name)")
        .unwrap();
    for event in events {
        assert!(
            switch_body.contains(&format!("'{event}' =>")),
            "effect_host.dart missing system event handler for {event}"
        );
    }
}

#[test]
fn native_and_flutter_channel_methods_match_the_capability_inventory() {
    let platform_swift = include_str!("../../../app/macos/Runner/PlatformChannel.swift");
    let swift_dispatch_sources = [
        (
            "FileChannelHandler.swift",
            include_str!("../../../app/macos/Runner/FileChannelHandler.swift"),
        ),
        (
            "ClipboardChannelHandler.swift",
            include_str!("../../../app/macos/Runner/ClipboardChannelHandler.swift"),
        ),
        (
            "ImageCaptureChannelHandler.swift",
            include_str!("../../../app/macos/Runner/ImageCaptureChannelHandler.swift"),
        ),
        (
            "SecureStoreChannelHandler.swift",
            include_str!("../../../app/macos/Runner/SecureStoreChannelHandler.swift"),
        ),
        (
            "ExternalAuthChannelHandler.swift",
            include_str!("../../../app/macos/Runner/ExternalAuthChannelHandler.swift"),
        ),
        (
            "LocalIPCChannelHandler.swift",
            include_str!("../../../app/macos/Runner/LocalIPCChannelHandler.swift"),
        ),
        (
            "WindowChannelHandler.swift",
            include_str!("../../../app/macos/Runner/WindowChannelHandler.swift"),
        ),
    ];
    for handler in [
        "FileChannelHandler",
        "ClipboardChannelHandler",
        "ImageCaptureChannelHandler",
        "SecureStoreChannelHandler",
        "ExternalAuthChannelHandler",
        "LocalIPCChannelHandler",
        "WindowChannelHandler",
    ] {
        assert!(
            platform_swift.contains(handler),
            "PlatformChannel.swift missing handler wiring for {handler}"
        );
    }
    let dart = include_str!("../../../app/lib/platform/platform_channel.dart");
    let native_calls = extract_swift_switch_methods(&swift_dispatch_sources);
    let flutter_calls = extract_dart_channel_methods(dart);
    // UI-only window ports accompany the Rust effect inventory.
    let expected: BTreeSet<_> = CAPABILITIES
        .iter()
        .copied()
        .chain([
            "openWindow",
            "closeWindow",
            "stateChanged",
            "windowInsets",
            "startWindowDrag",
            "performTitlebarDoubleClick",
            "performWindowControl",
            "setSecureInputActive",
            "setMenuItems",
            "setWindowPresentation",
            "promptWindowClose",
            "hideSecondaryWindow",
            "restoreSecondaryWindows",
            "closeSecondaryWindows",
            "completeTermination",
        ])
        .collect();
    assert_eq!(native_calls, expected);
    assert_eq!(flutter_calls, expected);
    for callback in [
        "requestClose",
        "windowWillClose",
        "applicationWillTerminate",
        "coordinateTermination",
    ] {
        assert!(!flutter_calls.contains(callback));
    }
}

#[test]
fn windows_cpp_channel_methods_and_events_match_the_capability_inventory() {
    let platform_cpp = include_str!("../../../app/windows/runner/platform_channel.cpp");
    assert!(platform_cpp.contains("\"keeva/platform\""));
    assert!(platform_cpp.contains("\"keeva/platform/events\""));

    let dart = include_str!("../../../app/lib/platform/platform_channel.dart");
    let windows_calls = extract_cpp_channel_methods(platform_cpp);
    let flutter_calls = extract_dart_channel_methods(dart);
    assert_eq!(windows_calls, flutter_calls);

    let (_, after_events) = platform_cpp
        .split_once("kSystemEvents = {")
        .expect("platform_channel.cpp missing `kSystemEvents`");
    let (events_block, _) = after_events
        .split_once('}')
        .expect("platform_channel.cpp missing `kSystemEvents` closing brace");
    let windows_events: BTreeSet<_> = events_block
        .lines()
        .flat_map(|line| extract_quoted_literals(strip_line_comment(line)))
        .collect();
    let expected_events: BTreeSet<_> = [
        "screenLocked",
        "willSleep",
        "didWake",
        "appActivated",
        "appDeactivated",
    ]
    .into_iter()
    .collect();
    assert_eq!(windows_events, expected_events);
    assert_effect_host_handles_system_events(&windows_events);

    let flutter_map_events: BTreeSet<_> = dart
        .match_indices("e['event'] == '")
        .map(|(index, prefix)| {
            let rest = &dart[index + prefix.len()..];
            rest.split_once('\'').unwrap().0
        })
        .collect();
    let mut windows_map_events = BTreeSet::new();
    for (index, prefix) in platform_cpp.match_indices("EncodableValue(\"event\")") {
        let rest = &platform_cpp[index + prefix.len()..];
        let (_, after_val) = rest
            .split_once("EncodableValue(")
            .expect("EmitEventMap missing event value");
        let name = extract_quoted_literals(after_val)
            .into_iter()
            .next()
            .expect("EmitEventMap missing event literal");
        windows_map_events.insert(name);
    }
    assert!(!windows_map_events.is_empty());
    assert_eq!(
        windows_map_events, flutter_map_events,
        "Windows map events must match Flutter PlatformChannel bidirectionally"
    );
    let window_manager_cpp = include_str!("../../../app/windows/runner/window_manager.cpp");
    let close_bindings_dart = include_str!("../../../app/lib/host/close_bindings.dart");
    for reverse_method in [
        "coordinateTermination",
        "requestClose",
        "windowWillClose",
        "applicationWillTerminate",
    ] {
        let quoted = format!("\"{reverse_method}\"");
        assert!(
            platform_cpp.contains(&quoted) || window_manager_cpp.contains(&quoted),
            "Windows host missing reverse InvokeMethod `{reverse_method}`"
        );
        let dart_quoted = format!("'{reverse_method}'");
        assert!(
            dart.contains(&dart_quoted) || close_bindings_dart.contains(&dart_quoted),
            "Flutter host missing reverse handler `{reverse_method}`"
        );
    }
    for name in windows_calls
        .iter()
        .chain(windows_events.iter())
        .chain(windows_map_events.iter())
    {
        let lower = name.to_ascii_lowercase();
        assert!(
            BANNED_WORDS.iter().all(|word| !lower.contains(word)),
            "Windows channel identifier `{name}` contains banned word"
        );
    }
}

#[test]
fn android_kotlin_channel_methods_and_events_match_the_capability_inventory() {
    let platform_handler = include_str!(
        "../../../app/android/app/src/main/kotlin/tech/taicheng/keeva/PlatformChannelHandler.kt"
    );
    let kotlin_dispatch_sources = [
        ("PlatformChannelHandler.kt", platform_handler),
        (
            "FileChannelDispatch.kt",
            include_str!(
                "../../../app/android/app/src/main/kotlin/tech/taicheng/keeva/FileChannelDispatch.kt"
            ),
        ),
        (
            "SecureStoreChannelDispatch.kt",
            include_str!(
                "../../../app/android/app/src/main/kotlin/tech/taicheng/keeva/SecureStoreChannelDispatch.kt"
            ),
        ),
        (
            "ClipboardChannelDispatch.kt",
            include_str!(
                "../../../app/android/app/src/main/kotlin/tech/taicheng/keeva/ClipboardChannelDispatch.kt"
            ),
        ),
        (
            "ImageCaptureChannelDispatch.kt",
            include_str!(
                "../../../app/android/app/src/main/kotlin/tech/taicheng/keeva/ImageCaptureChannelDispatch.kt"
            ),
        ),
        (
            "ExternalNavigationChannelDispatch.kt",
            include_str!(
                "../../../app/android/app/src/main/kotlin/tech/taicheng/keeva/ExternalNavigationChannelDispatch.kt"
            ),
        ),
    ];
    for delegate in [
        "FileChannelDispatch(",
        "SecureStoreChannelDispatch(",
        "ClipboardChannelDispatch(",
        "ImageCaptureChannelDispatch(",
        "ExternalNavigationChannelDispatch(",
    ] {
        assert!(
            platform_handler.contains(delegate),
            "PlatformChannelHandler.kt missing delegate wiring for {delegate}"
        );
    }

    let kotlin_calls = extract_kotlin_when_methods(&kotlin_dispatch_sources);

    // `stateChanged` is a UI-only port (see the macOS check); Android fans it out in-process.
    let expected_calls: BTreeSet<_> = CAPABILITIES
        .iter()
        .copied()
        .chain(["stateChanged"])
        .collect();
    assert_eq!(kotlin_calls, expected_calls);

    let (_, after_events) = platform_handler
        .split_once("val SYSTEM_EVENTS: List<String> = listOf(")
        .unwrap();
    let (events_block, _) = after_events.split_once(')').unwrap();
    let mut kotlin_events = BTreeSet::new();
    for line in events_block.lines() {
        let code = strip_line_comment(line);
        if let Some((_, after_open)) = code.split_once('"') {
            let (event_name, _) = after_open.split_once('"').unwrap();
            kotlin_events.insert(event_name);
        }
    }
    let expected_events: BTreeSet<_> = [
        "screenLocked",
        "willSleep",
        "didWake",
        "appActivated",
        "appDeactivated",
    ]
    .into_iter()
    .collect();
    assert_eq!(kotlin_events, expected_events);
    assert_effect_host_handles_system_events(&kotlin_events);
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

    let expected: BTreeSet<_> = [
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
    .collect();
    assert_eq!(kotlin_calls, expected);
    assert_eq!(flutter_calls, expected);

    // Dart sends no credential fields; the host releases credentials through JNI.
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

#[test]
fn native_and_flutter_channel_events_match_bidirectionally() {
    let platform_swift = include_str!("../../../app/macos/Runner/PlatformChannel.swift");
    let swift_event_sources = [
        (
            "FileChannelHandler.swift",
            include_str!("../../../app/macos/Runner/FileChannelHandler.swift"),
        ),
        (
            "LocalIPCChannelHandler.swift",
            include_str!("../../../app/macos/Runner/LocalIPCChannelHandler.swift"),
        ),
        (
            "WindowChannelHandler.swift",
            include_str!("../../../app/macos/Runner/WindowChannelHandler.swift"),
        ),
    ];
    assert!(
        !platform_swift.contains("\"event\": \""),
        "PlatformChannel.swift must not emit obsolete channel event maps"
    );
    let dart = include_str!("../../../app/lib/platform/platform_channel.dart");
    let mut native_events = BTreeSet::new();
    for &(path, source) in &swift_event_sources {
        let mut file_count = 0usize;
        for (index, prefix) in source.match_indices("\"event\": \"") {
            let rest = &source[index + prefix.len()..];
            let event_name = rest.split_once('"').unwrap().0;
            assert!(
                native_events.insert(event_name),
                "duplicate macOS event {event_name} in {path}"
            );
            file_count += 1;
        }
        assert!(file_count > 0, "{path} yielded no channel events");
    }
    let flutter_events: BTreeSet<_> = dart
        .match_indices("e['event'] == '")
        .map(|(index, prefix)| {
            let rest = &dart[index + prefix.len()..];
            rest.split_once('\'').unwrap().0
        })
        .collect();
    use keeva_platform::LocalIpcEvent;
    let ipc_events = [
        LocalIpcEvent::Connected {
            connection_id: String::new(),
            peer: String::new(),
        },
        LocalIpcEvent::Message {
            connection_id: String::new(),
            bytes: Zeroizing::default(),
        },
        LocalIpcEvent::Disconnected {
            connection_id: String::new(),
        },
    ];
    let expected: BTreeSet<_> = [
        "fileDropped",
        "menuSelected",
        "stateChanged",
        "windowInsetsChanged",
        "windowArgument",
    ]
    .into_iter()
    .chain(ipc_events.iter().map(LocalIpcEvent::channel_name))
    .collect();
    assert_eq!(native_events, expected);
    assert_eq!(flutter_events, expected);

    let swift_system_events: BTreeSet<_> = platform_swift
        .lines()
        .filter_map(|raw_line| {
            let trimmed = strip_line_comment(raw_line).trim();
            if trimmed.starts_with("observe(") {
                extract_quoted_literals(trimmed).last().copied()
            } else {
                None
            }
        })
        .collect();
    let expected_system_events: BTreeSet<_> = [
        "screenLocked",
        "willSleep",
        "didWake",
        "appActivated",
        "appDeactivated",
    ]
    .into_iter()
    .collect();
    assert_eq!(swift_system_events, expected_system_events);
    assert_effect_host_handles_system_events(&swift_system_events);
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
        platform.keychain_get("fixture", true).unwrap().as_slice(),
        b"test"
    );
    platform.keychain_delete("fixture").unwrap();
    assert_eq!(
        platform.keychain_get("fixture", true),
        Err(KeychainError::NotFound)
    );

    let previous = platform.clipboard_write("synthetic one", true).unwrap();
    let current = platform.clipboard_write("synthetic two", true).unwrap();
    assert_eq!(
        platform.clipboard_clear_if_token(&previous),
        ClipboardClearResult::OwnerChanged
    );
    assert_eq!(
        platform.clipboard_clear_if_token(&current),
        ClipboardClearResult::Cleared
    );
    assert_eq!(
        platform.clipboard_clear_if_token(&current),
        ClipboardClearResult::OwnerChanged
    );
}

#[test]
fn clipboard_clear_reports_each_result_with_the_request_token() {
    let mut platform = FakePlatform::default();
    let owner = platform.clipboard_write("synthetic", true).unwrap();
    platform.fail_next_clipboard_clear = true;
    platform.inject_raw_system_error("Posix", 5);
    for (token, result) in [
        (21, ClipboardClearResult::Failed),
        (22, ClipboardClearResult::Cleared),
        (23, ClipboardClearResult::OwnerChanged),
    ] {
        let (receipt, _) = execute_effect(
            &mut platform,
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
    let mut platform = FakePlatform::default();
    platform.next_clipboard_image = Some(Ok(vec![0, 255, 7, 0]));
    let (outcome, wake) = execute_effect(
        &mut platform,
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
    assert_eq!(platform.clipboard_image_requests, [(2048, 4_194_304)]);

    for (token, display_id, exclude_self) in [(0, None, true), (42, Some(19), false)] {
        platform.next_screen_image = Some(Ok(vec![13, 0, 250, 1]));
        let (outcome, wake) = execute_effect(
            &mut platform,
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
        platform.screen_image_requests,
        [
            (None, true, 3072, 8_388_608),
            (Some(19), false, 3072, 8_388_608)
        ]
    );
}

fn image_receipt(platform: &mut FakePlatform, screen: bool, token: u64) -> Outcome {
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
        let mut platform = FakePlatform::default();
        platform.next_clipboard_image = Some(Err(error));
        platform.next_screen_image = Some(Err(error));
        assert_eq!(
            image_receipt(&mut platform, false, 91),
            Outcome::ClipboardImageRead {
                token: 91,
                result: Err(error),
            }
        );
        assert_eq!(
            image_receipt(&mut platform, true, 17),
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
        let mut platform = FakePlatform::default();
        platform.next_clipboard_image = Some(Err(ImageReadError::PermissionDenied));
        platform.next_screen_image = Some(Err(ImageReadError::PermissionDenied));
        platform.inject_raw_system_error("NSPOSIXErrorDomain", 13);
        let (outcome, detail) = image_receipt(&mut platform, screen, 35).into_parts();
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

        platform.next_clipboard_image = Some(Err(ImageReadError::Failed));
        platform.next_screen_image = Some(Err(ImageReadError::Failed));
        platform.inject_raw_system_error("UntrustedImageDomain", 77777);
        assert_eq!(
            image_receipt(&mut platform, screen, 36).system_error(),
            None
        );

        platform.next_clipboard_image = Some(Ok(vec![0, 255, 7]));
        platform.next_screen_image = Some(Ok(vec![0, 255, 7]));
        platform.inject_raw_system_error("NSCocoaErrorDomain", 22);
        assert_eq!(
            image_receipt(&mut platform, screen, 37).system_error(),
            None
        );

        platform.next_clipboard_image = Some(Err(ImageReadError::Failed));
        platform.next_screen_image = Some(Err(ImageReadError::Failed));
        assert_eq!(
            image_receipt(&mut platform, screen, 38).system_error(),
            None
        );
    }
}

#[test]
fn image_debug_output_contains_only_operation_names_in_both_formats() {
    for (effect, expected) in [
        (
            Effect::ClipboardReadImage {
                token: 991122,
                max_edge_px: 2048,
                max_bytes: 4_194_304,
            },
            "Effect(\"clipboardReadImage\")",
        ),
        (
            Effect::CaptureScreenImage {
                token: 991122,
                display_id: Some(773344),
                exclude_self: true,
                max_edge_px: 3072,
                max_bytes: 8_388_608,
            },
            "Effect(\"captureScreenImage\")",
        ),
    ] {
        assert_eq!(format!("{effect:?}"), expected);
        assert_eq!(
            format!("{effect:#?}")
                .chars()
                .filter(|character| !character.is_whitespace() && *character != ',')
                .collect::<String>(),
            expected
        );
    }

    let bytes = Zeroizing::new(b"synthetic-image-sensitive-sentinel".to_vec());
    for (outcome, expected) in [
        (
            Outcome::ClipboardImageRead {
                token: 991122,
                result: Ok(bytes.clone()),
            },
            "ClipboardImageRead",
        ),
        (
            Outcome::ScreenImageCaptured {
                token: 991122,
                result: Ok(bytes),
            },
            "ScreenImageCaptured",
        ),
    ] {
        assert_eq!(format!("{outcome:?}"), expected);
        assert_eq!(format!("{outcome:#?}"), expected);
        let with_detail =
            outcome.with_system_error(Some(SystemErrorDetail::new(SystemErrorDomain::Posix, 13)));
        assert_eq!(format!("{with_detail:?}"), expected);
        assert_eq!(format!("{with_detail:#?}"), expected);
    }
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

fn receipt(host: &mut FakePlatform, effect: Effect) -> Outcome {
    let (outcome, wake) = execute_effect(host, effect);
    assert!(wake.is_none());
    outcome.expect("an atomic operation returns a receipt")
}

#[test]
fn local_transport_receipts_follow_the_connection_lifetime() {
    let mut host = FakePlatform::default();
    let endpoint = "fixture";
    assert_eq!(
        receipt(
            &mut host,
            Effect::LocalIpcListen {
                token: 12,
                endpoint: endpoint.into()
            }
        ),
        Outcome::LocalIpcListening {
            token: 12,
            result: Ok(())
        }
    );
    let connection_id = host.connect(endpoint).unwrap();
    let send = |token, id: &str| Effect::LocalIpcSend {
        token,
        connection_id: id.into(),
        bytes: vec![0, 255, 0, 7].into(),
    };
    assert_eq!(
        receipt(&mut host, send(2, &connection_id)),
        Outcome::LocalIpcSent {
            token: 2,
            result: Ok(())
        }
    );
    assert_eq!(host.sent_frames.len(), 1);
    assert_eq!(host.sent_frames[0].0, connection_id);
    assert_eq!(host.sent_frames[0].1.as_slice(), &[0, 255, 0, 7]);
    assert_eq!(
        receipt(
            &mut host,
            Effect::LocalIpcClose {
                token: 6,
                connection_id: connection_id.clone()
            }
        ),
        Outcome::LocalIpcClosed {
            token: 6,
            result: Ok(())
        }
    );
    assert_eq!(
        receipt(&mut host, send(3, &connection_id)),
        Outcome::LocalIpcSent {
            token: 3,
            result: Err(FileError::NotFound)
        }
    );
    let second = host.connect(endpoint).unwrap();
    assert_eq!(
        receipt(
            &mut host,
            Effect::LocalIpcStop {
                token: 30,
                endpoint: endpoint.into()
            }
        ),
        Outcome::LocalIpcStopped {
            token: 30,
            result: Ok(())
        }
    );
    assert_eq!(host.connect(endpoint), Err(FileError::NotFound));
    assert_eq!(
        receipt(&mut host, send(33, &second)),
        Outcome::LocalIpcSent {
            token: 33,
            result: Err(FileError::NotFound)
        }
    );
    assert_eq!(host.sent_frames.len(), 1);
}

#[test]
fn biometric_change_invalidates_material_and_allows_reenrollment() {
    let mut platform = FakePlatform::default();
    let policy = KeychainPolicy::BiometryCurrentSet;
    let device = KeychainPolicy::WhenUnlockedThisDeviceOnly;
    let hello = KeychainPolicy::WindowsHello;
    assert_eq!(device.as_str(), "whenUnlockedThisDeviceOnly");
    assert_eq!(hello.as_str(), "windowsHello");
    assert_ne!(hello, policy);
    platform.keychain_put("device", b"one", device).unwrap();
    platform.keychain_put("device", b"two", device).unwrap();
    platform.keychain_put("fixture", b"old", policy).unwrap();
    platform.change_biometry();
    assert_eq!(
        platform.keychain_get("device", false).unwrap().as_slice(),
        b"two"
    );
    assert_eq!(
        platform.keychain_get("fixture", true),
        Err(KeychainError::NotFound)
    );
    assert_eq!(platform.last_interactive, Some(true));
    platform.keychain_put("fixture", b"new", policy).unwrap();
    assert_eq!(
        platform.keychain_get("fixture", true).unwrap().as_slice(),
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
fn windows_error_domains_accept_only_the_registered_spellings() {
    for (raw, canonical) in [
        ("win32", "win32"),
        ("Win32", "win32"),
        ("hresult", "h_result"),
        ("HResult", "h_result"),
        ("h_result", "h_result"),
    ] {
        assert_eq!(
            SystemErrorDomain::parse(raw).map(SystemErrorDomain::as_str),
            Some(canonical)
        );
        let detail = SystemErrorDetail::from_whitelisted(raw, -2147024891)
            .expect("registered Windows domain");
        assert_eq!(detail.domain.as_str(), canonical);
        assert_eq!(detail.code, -2147024891);
    }
    for raw in [
        "WIN32", "HRESULT", "Hresult", "win32 ", " hresult", "hResult",
    ] {
        assert_eq!(SystemErrorDomain::parse(raw), None);
        assert_eq!(SystemErrorDetail::from_whitelisted(raw, -2147024891), None);
    }
}

#[test]
fn transport_error_domains_accept_only_the_registered_spellings() {
    for (raw, expected, canonical) in [
        ("http", SystemErrorDomain::Http, "http"),
        ("Http", SystemErrorDomain::Http, "http"),
        ("tls", SystemErrorDomain::Tls, "tls"),
        ("Tls", SystemErrorDomain::Tls, "tls"),
    ] {
        assert_eq!(SystemErrorDomain::parse(raw), Some(expected));
        assert_eq!(expected.as_str(), canonical);
        assert_eq!(
            SystemErrorDetail::from_whitelisted(raw, 407),
            Some(SystemErrorDetail::new(expected, 407))
        );
    }
    for raw in ["HTTP", "TLS", "http ", " tls", "synthetic-transport-domain"] {
        assert_eq!(SystemErrorDomain::parse(raw), None);
        assert_eq!(SystemErrorDetail::from_whitelisted(raw, 407), None);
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
            "androidBiometric",
            SystemErrorDomain::AndroidBiometric,
            "android_biometric",
        ),
        (
            "AndroidBiometric",
            SystemErrorDomain::AndroidBiometric,
            "android_biometric",
        ),
        (
            "android_keystore",
            SystemErrorDomain::AndroidKeystore,
            "android_keystore",
        ),
        (
            "androidKeystore",
            SystemErrorDomain::AndroidKeystore,
            "android_keystore",
        ),
        (
            "AndroidKeystore",
            SystemErrorDomain::AndroidKeystore,
            "android_keystore",
        ),
    ] {
        assert_eq!(SystemErrorDomain::parse(raw), Some(expected));
        assert_eq!(expected.as_str(), canonical);
        assert_eq!(
            SystemErrorDetail::from_whitelisted(raw, -25300),
            Some(SystemErrorDetail::new(expected, -25300))
        );
    }

    for unknown in [
        "",
        "CustomDomain",
        "CFErrorDomainMach",
        "sqlite",
        "cocoa ",
        "ANDROID_BIOMETRIC",
        "android_keystore ",
    ] {
        assert_eq!(SystemErrorDomain::parse(unknown), None);
        assert_eq!(SystemErrorDetail::from_whitelisted(unknown, 998877), None);
    }

    let file_fail = FileFailure::with_whitelisted(FileError::PermissionDenied, "Posix", 13);
    assert_eq!(file_fail.kind, FileError::PermissionDenied);
    assert_eq!(
        file_fail.system,
        Some(SystemErrorDetail::new(SystemErrorDomain::Posix, 13))
    );
    let unknown_keychain =
        KeychainFailure::with_whitelisted(KeychainError::Failed, "UnknownDomain", -42);
    assert_eq!(unknown_keychain.kind, KeychainError::Failed);
    assert_eq!(unknown_keychain.system, None);
}

#[test]
fn execute_effect_attaches_only_whitelisted_system_error_on_failure() {
    let mut platform = FakePlatform::default();
    platform.inject_file_failure(FileError::Io, "NSPOSIXErrorDomain", 5);
    let (receipt, _) = execute_effect(
        &mut platform,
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
        &mut platform,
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
    platform.next_open = Some("/missing.kdbx".into());
    let (receipt, _) = execute_effect(
        &mut platform,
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
            &mut platform,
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
fn file_error_unexpected_has_variant_only_debug_and_forwards_whitelisted_detail() {
    assert_ne!(FileError::Unexpected, FileError::Io);
    assert_ne!(FileError::Unexpected, FileError::OutcomeUncertain);
    assert_eq!(format!("{:?}", FileError::Unexpected), "Unexpected");
    assert_eq!(format!("{:#?}", FileError::Unexpected), "Unexpected");

    let mut platform = FakePlatform::default();
    platform.add_file("/case/write", b"old", true);
    let handle = platform.drop_handle("/case/write");
    let reference = platform.create_reference(&handle).unwrap().reference;

    platform.inject_file_failure(FileError::Unexpected, "NSPOSIXErrorDomain", 5);
    let (receipt, wake) = execute_effect(
        &mut platform,
        Effect::AtomicReplace {
            token: 41,
            reference: reference.clone(),
            bytes: Zeroizing::new(b"new".to_vec()),
        },
    );
    assert_eq!(wake, None);
    let receipt = receipt.unwrap();
    assert_eq!(format!("{receipt:?}"), "FileReplaced");
    assert_eq!(format!("{receipt:#?}"), "FileReplaced");
    let (inner, detail) = receipt.into_parts();
    assert_eq!(
        inner,
        Outcome::FileReplaced {
            token: 41,
            result: Err(FileError::Unexpected),
        }
    );
    assert_eq!(
        detail,
        Some(SystemErrorDetail::new(SystemErrorDomain::Posix, 5))
    );

    platform.inject_file_failure(FileError::Unexpected, "UntrustedDomain", 77777);
    let (receipt, wake) = execute_effect(
        &mut platform,
        Effect::AtomicReplace {
            token: 42,
            reference,
            bytes: Zeroizing::new(b"new".to_vec()),
        },
    );
    assert_eq!(wake, None);
    assert_eq!(
        receipt,
        Some(Outcome::FileReplaced {
            token: 42,
            result: Err(FileError::Unexpected),
        })
    );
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
    for (idx, (scope, expected_debug)) in scopes.iter().enumerate() {
        assert_eq!(format!("{scope:?}"), *expected_debug);
        assert_eq!(format!("{scope:#?}"), *expected_debug);
        for (other_idx, (other, _)) in scopes.iter().enumerate() {
            assert_eq!(scope == other, idx == other_idx);
        }
    }
}

#[test]
fn file_metadata_accepts_missing_display_name_and_preserves_none() {
    use keeva_platform::{CreatedFile, FileSelection, SaveGrant};

    let missing_selection = FileSelection {
        reference: "synthetic-ref".into(),
        display_name: None,
        directory: None,
        writable: Some(true),
    };
    let missing_grant = SaveGrant {
        token: "synthetic-grant".into(),
        display_name: None,
        directory: None,
        destination_identity: None,
    };
    let missing_created = CreatedFile {
        reference: "synthetic-created".into(),
        display_name: None,
        directory: None,
        identity: None,
    };
    assert_eq!(missing_selection.display_name, None);
    assert_eq!(missing_grant.display_name, None);
    assert_eq!(missing_created.display_name, None);

    let mut platform = FakePlatform::default();
    platform.omit_display_name = true;
    platform.add_file("/case/existing", b"old", true);
    platform.next_open = Some("/case/existing".into());
    let opened = platform.pick_open_file(&[]).unwrap().unwrap();
    assert_eq!(opened.display_name, None);
    assert_eq!(opened.directory.as_deref(), Some("/case"));

    let handle = platform.drop_handle("/case/existing");
    let dropped = platform.create_reference(&handle).unwrap();
    assert_eq!(dropped.display_name, None);

    platform.next_save = Some("/case/created".into());
    let grant = platform.pick_save_file("suggested", &[]).unwrap().unwrap();
    assert_eq!(grant.display_name, None);
    let created = platform.write_new_file(&grant.token, b"new").unwrap();
    assert_eq!(created.display_name, None);
    assert_eq!(
        platform
            .read_file(&created.reference, 3)
            .unwrap()
            .bytes
            .as_slice(),
        b"new"
    );
}

#[test]
fn linux_cpp_channel_methods_and_events_match_the_capability_inventory() {
    let platform_cc = include_str!("../../../app/linux/runner/platform_channel.cc");
    assert!(platform_cc.contains("\"keeva/platform\""));
    assert!(platform_cc.contains("\"keeva/platform/events\""));

    let dart = include_str!("../../../app/lib/platform/platform_channel.dart");
    let linux_calls = extract_cpp_channel_methods(platform_cc);
    let flutter_calls = extract_dart_channel_methods(dart);
    assert_eq!(linux_calls, flutter_calls);

    let (_, after_events) = platform_cc
        .split_once("kSystemEvents = {")
        .expect("platform_channel.cc missing `kSystemEvents`");
    let (events_block, _) = after_events
        .split_once('}')
        .expect("platform_channel.cc missing `kSystemEvents` closing brace");
    let linux_events: BTreeSet<_> = events_block
        .lines()
        .flat_map(|line| extract_quoted_literals(strip_line_comment(line)))
        .collect();
    let expected_events: BTreeSet<_> = [
        "screenLocked",
        "willSleep",
        "didWake",
        "appActivated",
        "appDeactivated",
    ]
    .into_iter()
    .collect();
    assert_eq!(linux_events, expected_events);
    assert_effect_host_handles_system_events(&linux_events);

    let flutter_map_events: BTreeSet<_> = dart
        .match_indices("e['event'] == '")
        .map(|(index, prefix)| {
            let rest = &dart[index + prefix.len()..];
            rest.split_once('\'').unwrap().0
        })
        .collect();
    let mut linux_map_events = BTreeSet::new();
    for (index, prefix) in platform_cc.match_indices("EmitEventMap(") {
        let rest = &platform_cc[index + prefix.len()..];
        let trimmed = rest.trim_start();
        if trimmed.starts_with('"')
            && let Some(name) = extract_quoted_literals(trimmed).into_iter().next()
        {
            linux_map_events.insert(name);
        }
    }
    assert!(!linux_map_events.is_empty());
    assert_eq!(
        linux_map_events, flutter_map_events,
        "Linux map events must match Flutter PlatformChannel bidirectionally"
    );

    let window_manager_cc = include_str!("../../../app/linux/runner/window_manager.cc");
    let close_bindings_dart = include_str!("../../../app/lib/host/close_bindings.dart");
    for reverse_method in [
        "coordinateTermination",
        "requestClose",
        "windowWillClose",
        "applicationWillTerminate",
    ] {
        let quoted = format!("\"{reverse_method}\"");
        assert!(
            platform_cc.contains(&quoted) || window_manager_cc.contains(&quoted),
            "Linux host missing reverse invoke `{reverse_method}`"
        );
        let dart_quoted = format!("'{reverse_method}'");
        assert!(
            dart.contains(&dart_quoted) || close_bindings_dart.contains(&dart_quoted),
            "Flutter host missing reverse handler `{reverse_method}`"
        );
    }
    for name in linux_calls
        .iter()
        .chain(linux_events.iter())
        .chain(linux_map_events.iter())
    {
        let lower = name.to_ascii_lowercase();
        assert!(
            BANNED_WORDS.iter().all(|word| !lower.contains(word)),
            "Linux channel identifier `{name}` contains banned word"
        );
    }
}
