use crate::HttpMethod;
use crate::connections::ConnectionKind;
use crate::remote::{RemoteEntryKind, normalize_webdav_base_url};

use super::*;

fn connection() -> ConnectionRecord {
    ConnectionRecord {
        connection_id: "synthetic-webdav".into(),
        kind: ConnectionKind::WebDav,
        display_name: "Synthetic WebDAV".into(),
        webdav_base_url: Some("https://synthetic.example/dav/".into()),
        dropbox_account_id: None,
        keychain_account: "remote-connection-v1:synthetic-webdav".into(),
    }
}

fn secret() -> WebDavSecret {
    WebDavSecret {
        username: "synthetic-user".into(),
        password: Zeroizing::new("synthetic-password".into()),
    }
}

fn response(status: u16, body: &[u8]) -> HttpResponse {
    HttpResponse {
        status,
        headers: Vec::new(),
        body: Zeroizing::new(body.to_vec()),
    }
}

fn header<'a>(request: &'a HttpRequest, name: &str) -> Option<&'a str> {
    request
        .headers
        .iter()
        .find(|header| header.name.eq_ignore_ascii_case(name))
        .map(|header| header.value.as_str())
}

fn response_with_headers(status: u16, body: &[u8], headers: &[(&str, &str)]) -> HttpResponse {
    let mut result = response(status, body);
    result.headers = headers
        .iter()
        .map(|(name, value)| HttpHeader {
            name: (*name).into(),
            value: Zeroizing::new((*value).into()),
        })
        .collect();
    result
}

#[test]
fn create_vault_path_stays_below_the_connection_directory() {
    let (path, file_name) = join_vault_path(&connection(), "/dav/team/", "  Synthetic  ")
        .expect("safe vault name must join the selected directory");
    assert!(
        path == "/dav/team/Synthetic.kdbx" && file_name == "Synthetic.kdbx",
        "new vault path must preserve its directory and add one database suffix"
    );
}

#[test]
fn create_vault_path_rejects_unsafe_names_and_preserves_one_suffix() {
    for name in [
        "",
        "  ",
        ".",
        "..",
        "vault..old",
        "a/b",
        "a\\b",
        "a\nb",
        "%2e%2e",
        "a%20b",
    ] {
        assert!(
            matches!(
                join_vault_path(&connection(), "/dav/", name),
                Err(WebDavError::InvalidPath)
            ),
            "unsafe new vault name must fail before any request"
        );
    }
    for name in ["a".repeat(251), "界".repeat(84)] {
        assert!(
            matches!(
                join_vault_path(&connection(), "/dav/", &name),
                Err(WebDavError::InvalidPath)
            ),
            "the completed database filename must fit its byte limit"
        );
    }
    let (path, file_name) = join_vault_path(&connection(), "team", "  Synthetic.KDBX ").unwrap();
    assert!(
        path == "/dav/team/Synthetic.KDBX" && file_name == "Synthetic.KDBX",
        "an existing database suffix must not be repeated or changed"
    );
    let (path, file_name) = join_vault_path(&connection(), "/dav/", "保险库").unwrap();
    assert!(
        path == "/dav/%E4%BF%9D%E9%99%A9%E5%BA%93.kdbx" && file_name == "保险库.kdbx",
        "Unicode names must keep their display name and canonical path"
    );
    assert!(
        matches!(
            join_vault_path(&connection(), "/elsewhere/", "Synthetic"),
            Err(WebDavError::InvalidPath)
        ),
        "selected directory must remain under the configured base"
    );
}

#[test]
fn conditional_get_only_sends_exact_strong_versions() {
    let connection = connection();
    let version = RemoteVersion("\"synthetic-etag\\opaque\"".into());
    assert!(is_strong_version(&version));
    let request =
        build_conditional_get_request(&connection, &secret(), "synthetic.kdbx", Some(&version))
            .unwrap();
    assert_eq!(header(&request, "If-None-Match"), Some(version.0.as_str()));
    assert_eq!(header(&request, "If-Match"), None);
    assert!(!request.mutating && request.body.is_empty());
    assert_eq!(
        request.max_response_bytes,
        crate::kdbx::MAX_DATABASE_BYTES as u64
    );
    let unconditional = build_get_request(&connection, &secret(), "synthetic.kdbx").unwrap();
    assert_eq!(header(&unconditional, "If-None-Match"), None);
    assert_eq!(
        build_conditional_get_request(&connection, &secret(), "synthetic.kdbx", None).unwrap(),
        unconditional
    );
    for valid in [
        "synthetic",
        "vFB2XpS-Rb6gyRaG-w9Fjw",
        "\"synthetic-etag\\opaque\"",
    ] {
        let version = RemoteVersion(valid.into());
        assert!(is_strong_version(&version));
        let request =
            build_conditional_get_request(&connection, &secret(), "synthetic.kdbx", Some(&version))
                .unwrap();
        assert_eq!(header(&request, "If-None-Match"), Some(valid));
    }
    for invalid in [
        "W/\"synthetic\"",
        "W/synthetic",
        "w/\"synthetic\"",
        "w/synthetic",
        "*",
        "",
        "\"\"",
        "\"synthetic",
        "synthetic\"",
        " \"synthetic\" ",
        "synthetic value",
        "a,b",
        "\"a\", \"b\"",
        "\"synthetic\ncontrol\"",
        "synthetic\ncontrol",
        "\"synthetic\"comma\"",
        "etag-\u{00e9}",
    ] {
        let version = RemoteVersion(invalid.into());
        assert!(
            !is_strong_version(&version),
            "expected invalid: {invalid:?}"
        );
        let request =
            build_conditional_get_request(&connection, &secret(), "synthetic.kdbx", Some(&version))
                .unwrap();
        assert_eq!(header(&request, "If-None-Match"), None);
    }
}

#[test]
fn conditional_get_accepts_not_modified_with_exact_or_absent_etag() {
    let connection = connection();
    let version = RemoteVersion("\"synthetic-cached\"".into());
    for headers in [
        vec![("ETag", "\"synthetic-cached\"")],
        vec![],
        vec![("Content-Length", "33554433")],
        vec![("etag", "\"synthetic-cached\""), ("Content-Length", "3")],
    ] {
        let outcome = parse_conditional_get_response(
            &connection,
            "synthetic.kdbx",
            response_with_headers(304, &[], &headers),
            Some(&version),
        )
        .unwrap();
        assert_eq!(
            outcome,
            GetOutcome::NotModified {
                remote_version: version.clone()
            }
        );
        assert!(!format!("{outcome:?}").contains("synthetic"));
    }
}

#[test]
fn conditional_get_rejects_unconfirmed_not_modified_responses() {
    let connection = connection();
    let version = RemoteVersion("\"synthetic-cached\"".into());
    for expected in [
        None,
        Some(RemoteVersion("W/\"synthetic-cached\"".into())),
        Some(RemoteVersion("W/synthetic-cached".into())),
        Some(RemoteVersion("*".into())),
        Some(RemoteVersion("".into())),
        Some(RemoteVersion("a,b".into())),
    ] {
        assert_eq!(
            parse_conditional_get_response(
                &connection,
                "synthetic.kdbx",
                response(304, &[]),
                expected.as_ref()
            ),
            Err(WebDavError::InvalidResponse)
        );
    }
    assert_eq!(
        parse_conditional_get_response(
            &connection,
            "synthetic.kdbx",
            response_with_headers(304, &[], &[("ETag", "synthetic-cached")]),
            Some(&version)
        ),
        Err(WebDavError::InvalidResponse),
        "304 must reject quoted-expected vs unquoted-response mismatch"
    );
    let unquoted = RemoteVersion("synthetic-cached".into());
    assert_eq!(
        parse_conditional_get_response(
            &connection,
            "synthetic.kdbx",
            response_with_headers(304, &[], &[("ETag", "synthetic-cached")]),
            Some(&unquoted)
        ),
        Ok(GetOutcome::NotModified {
            remote_version: unquoted.clone()
        })
    );
    assert_eq!(
        parse_conditional_get_response(
            &connection,
            "synthetic.kdbx",
            response_with_headers(304, &[], &[("ETag", "\"synthetic-cached\"")]),
            Some(&unquoted)
        ),
        Err(WebDavError::InvalidResponse),
        "304 must reject unquoted-expected vs quoted-response mismatch"
    );
    assert_eq!(
        parse_conditional_get_response(
            &connection,
            "synthetic.kdbx",
            response(304, &[1]),
            Some(&version)
        ),
        Err(WebDavError::InvalidResponse)
    );
    for headers in [
        vec![("ETag", "\"synthetic-changed\"")],
        vec![("ETag", "W/\"synthetic-cached\"")],
        vec![("ETag", "W/synthetic-cached")],
        vec![("ETag", "\"\"")],
        vec![("ETag", " \"synthetic-cached\" ")],
        vec![
            ("ETag", "\"synthetic-cached\""),
            ("etag", "\"synthetic-cached\""),
        ],
    ] {
        assert_eq!(
            parse_conditional_get_response(
                &connection,
                "synthetic.kdbx",
                response_with_headers(304, &[], &headers),
                Some(&version)
            ),
            Err(WebDavError::InvalidResponse)
        );
    }
    for path in [
        "../synthetic.kdbx",
        "/outside/synthetic.kdbx",
        "https://other.example/dav/synthetic.kdbx",
    ] {
        assert!(
            parse_conditional_get_response(&connection, path, response(304, &[]), Some(&version))
                .is_err()
        );
    }
    let mut invalid_connection = connection;
    invalid_connection.webdav_base_url = Some("https://synthetic.example/dav/../escape/".into());
    assert_eq!(
        parse_conditional_get_response(
            &invalid_connection,
            "synthetic.kdbx",
            response(304, &[]),
            Some(&version)
        ),
        Err(WebDavError::InvalidConnection)
    );
}

#[test]
fn conditional_get_falls_back_to_bounded_download_for_modified_responses() {
    let connection = connection();
    let old_version = RemoteVersion("\"synthetic-old\"".into());
    let headers = [("ETag", "\"synthetic-new\""), ("Content-Length", "3")];
    let read = parse_get_response(
        &connection,
        "synthetic.kdbx",
        response_with_headers(200, &[1, 2, 3], &headers),
    )
    .unwrap();
    assert_eq!(
        parse_conditional_get_response(
            &connection,
            "synthetic.kdbx",
            response_with_headers(200, &[1, 2, 3], &headers),
            Some(&old_version)
        ),
        Ok(GetOutcome::Modified(read))
    );
    assert_eq!(
        parse_conditional_get_response(
            &connection,
            "synthetic.kdbx",
            response_with_headers(200, &[1], &[("Content-Length", "2")]),
            Some(&old_version)
        ),
        Err(WebDavError::InvalidResponse)
    );
    assert_eq!(
        parse_conditional_get_response(
            &connection,
            "synthetic.kdbx",
            response(401, &[]),
            Some(&old_version)
        ),
        Err(WebDavError::AuthExpired)
    );
}

#[test]
fn validated_cached_source_matches_online_download_identity_and_permissions() {
    let mut connection = connection();
    connection.webdav_base_url = Some("HTTPS://SYNTHETIC.EXAMPLE:443/dav".into());
    let version = RemoteVersion("\"synthetic-cached\"".into());
    let read = parse_get_response(
        &connection,
        "a%20folder/synthetic.kdbx",
        response_with_headers(200, &[1, 2, 3], &[("ETag", "\"synthetic-cached\"")]),
    )
    .unwrap();
    let cached = source_read_from_cached(
        &connection,
        "/dav/a%20folder/synthetic.kdbx",
        Zeroizing::new(vec![1, 2, 3]),
        version.clone(),
    )
    .unwrap();
    assert_eq!(cached, read);
    assert!(cached.file.writable == Some(true) && cached.mode == super::super::SourceMode::Online);
    assert_eq!(
        source_read_from_cached(
            &connection,
            "synthetic.kdbx",
            Zeroizing::new(vec![0; crate::kdbx::MAX_DATABASE_BYTES + 1]),
            version.clone()
        ),
        Err(WebDavError::TooLarge)
    );
    for invalid in ["W/\"synthetic-cached\"", "*", "\"\""] {
        assert_eq!(
            source_read_from_cached(
                &connection,
                "synthetic.kdbx",
                Zeroizing::new(vec![1]),
                RemoteVersion(invalid.into())
            ),
            Err(WebDavError::InvalidResponse)
        );
    }
    assert!(
        source_read_from_cached(
            &connection,
            "/outside/synthetic.kdbx",
            Zeroizing::new(vec![1]),
            version
        )
        .is_err()
    );
}

#[test]
fn bounded_download_preserves_identity_and_strong_versions_without_weak_upgrade() {
    let connection = connection();
    let request = build_get_request(&connection, &secret(), "synthetic.kdbx").unwrap();
    assert!(
        request.method == HttpMethod::Get
            && !request.mutating
            && request.url.as_str() == "https://synthetic.example/dav/synthetic.kdbx"
            && header(&request, "Accept-Encoding") == Some("identity")
            && header(&request, "Authorization")
                == Some("Basic c3ludGhldGljLXVzZXI6c3ludGhldGljLXBhc3N3b3Jk"),
        "download must stay scoped and use zeroizing Basic authorization"
    );
    assert!(
        request.max_response_bytes == 32 * 1024 * 1024
            && request.connect_timeout_ms == 10_000
            && request.total_timeout_ms == 30_000,
        "download must carry the database and whole-request time budgets"
    );
    let read = parse_get_response(
        &connection,
        "synthetic.kdbx",
        response_with_headers(200, &[1, 2, 3], &[("ETag", "\"synthetic-old\"")]),
    )
    .unwrap();
    assert!(
        read.file.bytes.as_slice() == [1, 2, 3]
            && read.file.writable == Some(true)
            && read.remote_version == Some(RemoteVersion("\"synthetic-old\"".into()))
            && read.mode == super::super::SourceMode::Online,
        "exact strong ETag must authorize online writes without altering ciphertext"
    );
    let identity = read.file.identity.unwrap();
    assert!(
        identity.scope == "webdav:synthetic-webdav:https://synthetic.example"
            && identity.value == "/dav/synthetic.kdbx",
        "identity must contain connection, normalized origin and path, never ETag"
    );
    let changed = parse_get_response(
        &connection,
        "/dav/synthetic.kdbx",
        response_with_headers(200, &[4, 5, 6], &[("etag", "\"synthetic-new\"")]),
    )
    .unwrap();
    assert!(
        changed.file.identity == Some(identity.clone()),
        "a content revision must not change file object identity"
    );
    for unquoted in ["synthetic-unquoted", "vFB2XpS-Rb6gyRaG-w9Fjw"] {
        let read = parse_get_response(
            &connection,
            "synthetic.kdbx",
            response_with_headers(200, &[1], &[("ETag", unquoted)]),
        )
        .unwrap();
        assert!(
            read.file.writable == Some(true)
                && read.remote_version == Some(RemoteVersion(unquoted.into()))
                && read.file.identity == Some(identity.clone()),
            "valid unquoted strong ETag must be preserved verbatim"
        );
    }
    for etag in [
        None,
        Some("W/\"synthetic-weak\""),
        Some("W/synthetic-weak"),
        Some("w/\"synthetic-weak\""),
        Some("w/synthetic-weak"),
        Some(""),
        Some("\"\""),
        Some("*"),
        Some("\"synthetic-unclosed"),
        Some("synthetic-unopened\""),
        Some(" \"synthetic-whitespace\" "),
        Some("synthetic whitespace"),
        Some("a,b"),
        Some("\"synthetic\"comma\""),
        Some("\"synthetic\ncontrol\""),
        Some("synthetic\ncontrol"),
        Some("etag-\u{00e9}"),
    ] {
        let headers: Vec<_> = etag.map(|value| ("ETag", value)).into_iter().collect();
        let read = parse_get_response(
            &connection,
            "synthetic.kdbx",
            response_with_headers(200, &[1], &headers),
        )
        .unwrap();
        assert!(
            read.file.writable == Some(false)
                && read.remote_version.is_none()
                && read.file.identity == Some(identity.clone()),
            "weak, absent or invalid ETag must never be upgraded to writable"
        );
    }
    for encoding in ["gzip", "br", "identity, gzip"] {
        assert!(
            parse_get_response(
                &connection,
                "synthetic.kdbx",
                response_with_headers(200, &[1], &[("Content-Encoding", encoding)])
            ) == Err(WebDavError::Unsupported),
            "encoded representations must not acquire a misleading ETag"
        );
    }
    assert!(
        parse_get_response(
            &connection,
            "synthetic.kdbx",
            response_with_headers(200, &[1], &[("ETag", "\"a\""), ("etag", "\"b\"")])
        ) == Err(WebDavError::InvalidResponse),
        "duplicate validators must not select an arbitrary version"
    );
    assert!(
        parse_get_response(
            &connection,
            "synthetic.kdbx",
            response_with_headers(200, &[1], &[("Content-Length", "33554433")])
        ) == Err(WebDavError::TooLarge),
        "declared length must obey the database budget"
    );
    let oversized = vec![0; 32 * 1024 * 1024 + 1];
    assert!(
        parse_get_response(&connection, "synthetic.kdbx", response(200, &oversized))
            == Err(WebDavError::TooLarge),
        "unknown-length bodies must obey the database budget"
    );
    for (status, expected) in [
        (401, WebDavError::AuthExpired),
        (403, WebDavError::AuthExpired),
        (404, WebDavError::NotFound),
        (503, WebDavError::NetworkUnavailable),
        (206, WebDavError::InvalidResponse),
        (302, WebDavError::InvalidResponse),
    ] {
        assert!(
            parse_get_response(&connection, "synthetic.kdbx", response(status, &[]))
                == Err(expected),
            "download status must remain typed without inspecting error text"
        );
    }
    for path in [
        "../synthetic.kdbx",
        "https://other.example/dav/synthetic.kdbx",
        "/outside/synthetic.kdbx",
    ] {
        assert!(
            build_get_request(&connection, &secret(), path).is_err(),
            "downloads must not send credentials outside their configured directory"
        );
    }
    assert!(
        format!("{changed:?}") == "SourceRead { .. }",
        "read Debug must redact bytes and ETag"
    );
}

#[test]
fn conditional_put_keeps_exact_validator_and_classifies_unconfirmed_receipts() {
    let connection = connection();
    let version = RemoteVersion("\"synthetic-etag\\opaque\"".into());
    let request = build_put_request(
        &connection,
        &secret(),
        "synthetic.kdbx",
        PutCondition::Update(&version),
        Zeroizing::new(vec![1, 2, 3]),
    )
    .unwrap();
    assert!(
        request.method == HttpMethod::Put
            && request.mutating
            && request.url.as_str() == "https://synthetic.example/dav/synthetic.kdbx"
            && request.body.as_slice() == [1, 2, 3]
            && header(&request, "If-Match") == Some("\"synthetic-etag\\opaque\"")
            && header(&request, "If-None-Match").is_none()
            && header(&request, "Content-Type") == Some("application/octet-stream")
            && header(&request, "Accept-Encoding") == Some("identity"),
        "update must preserve the exact quoted validator and candidate ciphertext"
    );
    assert!(
        request.connect_timeout_ms == 10_000
            && request.total_timeout_ms == 120_000
            && request.max_response_bytes == 4 * 1024 * 1024,
        "write receipt must carry bounded metadata and a whole-request write budget"
    );
    let create = build_put_request(
        &connection,
        &secret(),
        "new.kdbx",
        PutCondition::Create,
        Zeroizing::new(vec![4, 5]),
    )
    .unwrap();
    assert!(
        create.mutating
            && header(&create, "If-None-Match") == Some("*")
            && header(&create, "If-Match").is_none(),
        "creation must use non-overwrite precondition without a version validator"
    );
    let unquoted = RemoteVersion("vFB2XpS-Rb6gyRaG-w9Fjw".into());
    let unquoted_put = build_put_request(
        &connection,
        &secret(),
        "synthetic.kdbx",
        PutCondition::Update(&unquoted),
        Zeroizing::new(vec![1, 2, 3]),
    )
    .unwrap();
    assert_eq!(
        header(&unquoted_put, "If-Match"),
        Some("vFB2XpS-Rb6gyRaG-w9Fjw")
    );
    for invalid in [
        "W/\"synthetic\"",
        "W/synthetic",
        "w/\"synthetic\"",
        "w/synthetic",
        "*",
        "",
        "\"\"",
        "\"synthetic",
        "synthetic\"",
        " \"synthetic\" ",
        "synthetic value",
        "a,b",
        "\"synthetic\ncontrol\"",
        "synthetic\ncontrol",
        "etag-\u{00e9}",
    ] {
        assert!(
            build_put_request(
                &connection,
                &secret(),
                "synthetic.kdbx",
                PutCondition::Update(&RemoteVersion(invalid.into())),
                Zeroizing::new(vec![1])
            )
            .is_err(),
            "invalid versions must not become an unconditional or wildcard update"
        );
    }
    for path in [
        "../outside.kdbx",
        "/outside/synthetic.kdbx",
        "https://other.example/dav/new.kdbx",
        "/dav/new.kdbx?synthetic",
        "/dav/%2e%2e/new.kdbx",
    ] {
        for condition in [PutCondition::Create, PutCondition::Update(&version)] {
            assert!(
                build_put_request(
                    &connection,
                    &secret(),
                    path,
                    condition,
                    Zeroizing::new(vec![1])
                )
                .is_err(),
                "both creation and update must enforce credential and path scope"
            );
        }
    }
    assert!(
        build_put_request(
            &connection,
            &secret(),
            "synthetic.kdbx",
            PutCondition::Update(&version),
            Zeroizing::new(vec![0; 32 * 1024 * 1024 + 1])
        ) == Err(WebDavError::TooLarge),
        "candidate ciphertext must obey the database budget before a write can be emitted"
    );
    for status in [200, 201, 204] {
        assert!(
            classify_put_response(&response(status, &[])) == Ok(()),
            "PUT success is only a receipt; Core still owns authenticated readback"
        );
    }
    for (status, expected) in [
        (412, WebDavError::Conflict),
        (401, WebDavError::AuthExpired),
        (403, WebDavError::AuthExpired),
        (500, WebDavError::OutcomeUncertain),
        (503, WebDavError::OutcomeUncertain),
        (404, WebDavError::NotFound),
        (409, WebDavError::InvalidResponse),
        (302, WebDavError::InvalidResponse),
        (428, WebDavError::Unsupported),
    ] {
        assert!(
            classify_put_response(&response(status, &[])) == Err(expected),
            "precondition conflict, authorization and unconfirmed write must remain separate"
        );
    }
    assert!(
        !format!("{request:?}").contains("synthetic")
            && format!("{:?}", PutCondition::Update(&version)) == "PutCondition { .. }",
        "write Debug must redact validators, paths and candidate bytes"
    );
}

#[test]
fn directory_xml_accepts_safe_character_syntax_without_expanding_custom_entities() {
    let connection = connection();
    let xml = br#"<multistatus xmlns="DAV:" safe="&amp;&lt;&gt;&quot;&apos;&#65;&#x1F600;">
 <response><href>/dav/a&amp;b.kdbx</href><propstat><prop><resourcetype/><getetag>&quot;synthetic&amp;&lt;&gt;&apos;&quot;</getetag></prop><status>HTTP/1.1 200 OK</status></propstat></response>
 <response><href>/dav/&#x4E2D;.kdbx</href><propstat><prop safe="&#65;"><resourcetype/></prop><status>HTTP/1.1 200 OK</status></propstat></response>
 <response><href><![CDATA[/dav/cdata&name.kdbx]]></href><propstat><prop><resourcetype/><getetag><![CDATA["synthetic-cdata"]]></getetag></prop><status>HTTP/1.1 200 OK</status></propstat></response>
</multistatus>"#;
    let browse = parse_propfind_response(&connection, "/", response(207, xml)).unwrap();
    assert!(
        browse.entries.len() == 3
            && browse
                .entries
                .iter()
                .any(|entry| entry.path == "/dav/a&b.kdbx"
                    && entry.display_name == "a&b.kdbx"
                    && entry.remote_version == Some(RemoteVersion("\"synthetic&<>'\"".into())))
            && browse
                .entries
                .iter()
                .any(|entry| entry.path == "/dav/%E4%B8%AD.kdbx" && entry.display_name == "中.kdbx")
            && browse
                .entries
                .iter()
                .any(|entry| entry.path == "/dav/cdata&name.kdbx"
                    && entry.remote_version == Some(RemoteVersion("\"synthetic-cdata\"".into()))),
        "predefined, Unicode numeric and bounded CDATA text must preserve safe DAV properties"
    );
    for xml in [
        br#"<multistatus xmlns="DA&#86;:"><response><href>/dav/numeric.kdbx</href><propstat><prop><resourcetype/></prop><status>HTTP/1.1 200 OK</status></propstat></response></multistatus>"#.as_slice(),
        br#"<d:multistatus xmlns:d="D&#65;V:"><d:response><d:href>/dav/numeric.kdbx</d:href><d:propstat><d:prop><d:resourcetype/></d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat></d:response></d:multistatus>"#.as_slice(),
    ] {
        let browse = parse_propfind_response(&connection, "/", response(207, xml)).unwrap();
        assert!(
            browse.entries.len() == 1 && browse.entries[0].path == "/dav/numeric.kdbx",
            "numeric character syntax in default and prefixed DAV namespaces must preserve the namespace URI"
        );
    }
    for reference in [
        "&custom;",
        "&external;",
        "&#0;",
        "&#x1;",
        "&#xD800;",
        "&#x110000;",
        "&#xFFFE;",
        "&#xFFFF;",
        "&#notdecimal;",
    ] {
        let attribute_xml = format!("<multistatus xmlns='DAV:' ignored='{reference}'/>");
        assert!(
            parse_propfind_response(&connection, "/", response(207, attribute_xml.as_bytes()))
                == Err(WebDavError::InvalidResponse),
            "ignored XML attributes must not hide custom entities or illegal Unicode references"
        );
        let text_xml =
            format!("<multistatus xmlns='DAV:'><ignored>{reference}</ignored></multistatus>");
        assert!(
            parse_propfind_response(&connection, "/", response(207, text_xml.as_bytes()))
                == Err(WebDavError::InvalidResponse),
            "ignored XML text must not hide custom entities or illegal Unicode references"
        );
    }
    let mut invalid_utf8 = b"<multistatus xmlns='DAV:'><![CDATA[".to_vec();
    invalid_utf8.push(0xff);
    invalid_utf8.extend_from_slice(b"]]></multistatus>");
    assert!(
        parse_propfind_response(&connection, "/", response(207, &invalid_utf8))
            == Err(WebDavError::InvalidResponse),
        "CDATA must be valid UTF-8 before it becomes metadata"
    );
}

#[test]
fn scoped_directory_browse_is_bounded_and_never_widens_credentials() {
    let connection = connection();
    let request = build_propfind_request(&connection, &secret(), "/").unwrap();
    assert!(
        request.method == HttpMethod::Propfind && !request.mutating,
        "browse must issue one non-mutating PROPFIND"
    );
    assert!(
        request.url.as_str() == "https://synthetic.example/dav/"
            && header(&request, "Depth") == Some("1")
            && header(&request, "Accept-Encoding") == Some("identity")
            && header(&request, "Content-Type") == Some("application/xml; charset=utf-8"),
        "browse request must remain at the configured directory with Depth 1"
    );
    assert!(
        request.max_response_bytes == 4 * 1024 * 1024
            && request.connect_timeout_ms == 10_000
            && request.total_timeout_ms == 30_000,
        "browse must carry the metadata and total time budgets"
    );
    assert!(
        String::from_utf8_lossy(&request.body).contains("DAV:")
            && String::from_utf8_lossy(&request.body).contains("resourcetype"),
        "PROPFIND must request DAV resource properties"
    );
    assert!(
        !format!("{request:?}").contains("synthetic"),
        "request Debug must redact URLs and credentials"
    );

    for byte in (0_u8..=31).chain(std::iter::once(127)) {
        let mut unsafe_secret = secret();
        unsafe_secret.password = Zeroizing::new(format!("synthetic{}password", char::from(byte)));
        assert!(
            build_propfind_request(&connection, &unsafe_secret, "/").is_err(),
            "Basic passwords must reject ASCII control characters before credentials become a request"
        );
        let mut unsafe_secret = secret();
        unsafe_secret.username = format!("synthetic{}user", char::from(byte));
        assert!(
            build_propfind_request(&connection, &unsafe_secret, "/").is_err(),
            "Basic usernames must reject ASCII control characters before credentials become a request"
        );
    }
    for password in ["", "synthetic:password"] {
        let mut valid_secret = secret();
        valid_secret.password = Zeroizing::new(password.into());
        assert!(
            build_propfind_request(&connection, &valid_secret, "/").is_ok(),
            "Basic passwords may be empty or contain a colon"
        );
    }

    let listing = br#"<?xml version="1.0"?>
<d:multistatus xmlns:d="DAV:" xmlns:x="urn:not-dav">
 <d:response><d:href>/dav/</d:href><d:propstat><d:prop><d:resourcetype><d:collection/></d:resourcetype></d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat></d:response>
 <d:response><d:href>/dav/z.KDBX</d:href><d:propstat><d:prop><d:resourcetype/><d:getetag>"synthetic-z"</d:getetag></d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat></d:response>
 <d:response><d:href>https://synthetic.example/dav/a%20folder/</d:href><d:propstat><d:prop><d:resourcetype><d:collection/></d:resourcetype></d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat></d:response>
 <d:response><d:href>/dav/a.kdbx</d:href><d:propstat><d:prop><d:resourcetype/></d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat><d:propstat><d:prop><d:getetag>"not-authoritative"</d:getetag></d:prop><d:status>HTTP/1.1 404 Missing</d:status></d:propstat></d:response>
 <d:response><d:href>/dav/notes.txt</d:href><d:propstat><d:prop><d:resourcetype/></d:prop><d:status>HTTP/1.1 200 OK</d:status></d:propstat></d:response>
 <d:response><d:href>/dav/denied.kdbx</d:href><d:propstat><d:prop><d:resourcetype/></d:prop><d:status>HTTP/1.1 403 Denied</d:status></d:propstat></d:response>
 <x:response><x:href>/dav/fake.kdbx</x:href><x:propstat><x:prop><x:resourcetype/></x:prop><x:status>HTTP/1.1 200 OK</x:status></x:propstat></x:response>
</d:multistatus>"#;
    let browse = parse_propfind_response(&connection, "/", response(207, listing)).unwrap();
    assert!(
        browse.connection_id == "synthetic-webdav" && browse.folder_path == "/dav/",
        "browse must preserve its connection and canonical folder"
    );
    let entries: Vec<_> = browse
        .entries
        .iter()
        .map(|entry| (entry.path.as_str(), entry.display_name.as_str(), entry.kind))
        .collect();
    assert!(
        entries
            == [
                ("/dav/a%20folder/", "a folder", RemoteEntryKind::Folder),
                ("/dav/a.kdbx", "a.kdbx", RemoteEntryKind::Vault),
                ("/dav/z.KDBX", "z.KDBX", RemoteEntryKind::Vault),
            ],
        "browse must offer only successful DAV folders and vaults in stable order"
    );
    assert!(
        browse.entries[1].remote_version.is_none()
            && browse.entries[2].remote_version == Some(RemoteVersion("\"synthetic-z\"".into())),
        "only a successful propstat can provide a strong version"
    );
    assert!(
        format!("{browse:?}") == "RemoteBrowse { .. }"
            && format!("{:?}", browse.entries[0]) == "RemoteEntry { .. }",
        "browse Debug must redact all remote paths and metadata"
    );

    for path in [
        "../escape.kdbx",
        "/dav/../escape.kdbx",
        "/dav/%2e%2e/escape.kdbx",
        "/dav/%252e%252e/escape.kdbx",
        "/dav/a%2fb.kdbx",
        "/dav/%00bad.kdbx",
        "/dav/%0Abad.kdbx",
        "/dav/a.kdbx?token=x",
        "/dav/a.kdbx#fragment",
        "/davish/a.kdbx",
        "https://other.example/dav/a.kdbx",
        "http://synthetic.example/dav/a.kdbx",
        "//other.example/dav/a.kdbx",
        "https://@synthetic.example/dav/a.kdbx",
        "/dav/a\\b.kdbx",
    ] {
        assert!(
            normalize_path(&connection, path).is_err(),
            "invalid path must not widen scope or normalize away unsafe input"
        );
        let xml = format!(
            "<multistatus xmlns=\"DAV:\"><response><href>{path}</href><propstat><prop><resourcetype/></prop><status>HTTP/1.1 200 OK</status></propstat></response></multistatus>"
        );
        assert!(
            parse_propfind_response(&connection, "/", response(207, xml.as_bytes())).is_err(),
            "untrusted href must fail closed before credentials can be reused"
        );
    }
    for base in [
        "https://synthetic.example/dav/../escape/",
        "https://synthetic.example/dav/%2e%2e/escape/",
        "https://synthetic.example/dav/%252e%252e/escape/",
        "https://synthetic.example/dav/%00bad/",
    ] {
        assert!(
            normalize_webdav_base_url(base).is_err(),
            "configuration must reject traversal before the URL parser erases it"
        );
    }
    for xml in [
        b"<!DOCTYPE x [<!ENTITY y 'synthetic'>]><multistatus xmlns='DAV:'/>".as_slice(),
        b"<multistatus xmlns='DAV:'><response><href>&external;</href></response></multistatus>",
        b"<multistatus xmlns='not-dav'/>",
        b"<multistatus xmlns='DAV:'><response>",
    ] {
        assert!(
            parse_propfind_response(&connection, "/", response(207, xml)).is_err(),
            "DTD, entities, wrong root namespace and malformed XML must be rejected"
        );
    }
    let oversized = vec![b' '; 4 * 1024 * 1024 + 1];
    assert!(
        parse_propfind_response(&connection, "/", response(207, &oversized))
            == Err(WebDavError::TooLarge),
        "metadata must be bounded before XML parsing"
    );
    let deep = format!(
        "<multistatus xmlns='DAV:'>{}{}</multistatus>",
        "<unknown>".repeat(65),
        "</unknown>".repeat(65)
    );
    assert!(
        parse_propfind_response(&connection, "/", response(207, deep.as_bytes())).is_err(),
        "unknown XML elements must not bypass the nesting budget"
    );
}

#[test]
fn propfind_rejects_conflicting_etags_duplicate_href_and_oversized_depth() {
    let connection = connection();
    let conflicting = br#"<multistatus xmlns="DAV:"><response><href>/dav/vault.kdbx</href><propstat><prop><resourcetype/><getetag>"a"</getetag></prop><status>HTTP/1.1 200 OK</status></propstat><propstat><prop><getetag>"b"</getetag></prop><status>HTTP/1.1 200 OK</status></propstat></response></multistatus>"#;
    assert_eq!(
        parse_propfind_response(&connection, "/", response(207, conflicting)),
        Err(WebDavError::InvalidResponse)
    );
    let duplicate_href = br#"<multistatus xmlns="DAV:"><response><href>/dav/a.kdbx</href><href>/dav/b.kdbx</href><propstat><prop><resourcetype/></prop><status>HTTP/1.1 200 OK</status></propstat></response></multistatus>"#;
    assert_eq!(
        parse_propfind_response(&connection, "/", response(207, duplicate_href)),
        Err(WebDavError::InvalidResponse)
    );
    let unquoted = br#"<multistatus xmlns="DAV:"><response><href>/dav/v.kdbx</href><propstat><prop><resourcetype/><getetag>vFB2XpS-Rb6gyRaG-w9Fjw</getetag></prop><status>HTTP/1.1 200 OK</status></propstat></response></multistatus>"#;
    let browse = parse_propfind_response(&connection, "/", response(207, unquoted)).unwrap();
    assert_eq!(browse.entries.len(), 1);
    assert_eq!(
        browse.entries[0].remote_version,
        Some(RemoteVersion("vFB2XpS-Rb6gyRaG-w9Fjw".into()))
    );
}

#[test]
fn exists_check_request_and_response_classification_fail_closed() {
    let connection = connection();
    let req = build_exists_request(&connection, &secret(), "/dav/new.kdbx").unwrap();
    assert_eq!(req.method, HttpMethod::Propfind);
    assert!(!req.mutating);
    assert_eq!(req.url.as_str(), "https://synthetic.example/dav/new.kdbx");
    assert_eq!(header(&req, "Depth"), Some("0"));
    assert_eq!(header(&req, "Accept-Encoding"), Some("identity"));
    assert_eq!(
        header(&req, "Content-Type"),
        Some("application/xml; charset=utf-8")
    );
    assert_eq!(req.max_response_bytes, MAX_METADATA_BYTES as u64);
    assert_eq!(
        build_exists_request(&connection, &secret(), "/dav/folder/").unwrap_err(),
        WebDavError::InvalidPath
    );
    assert_eq!(
        build_exists_request(&connection, &secret(), "/outside/new.kdbx").unwrap_err(),
        WebDavError::InvalidPath
    );

    assert_eq!(classify_exists_response(&response(404, b"")), Ok(false));
    assert_eq!(classify_exists_response(&response(200, b"")), Ok(true));
    assert_eq!(classify_exists_response(&response(207, b"")), Ok(true));
    for (status, expected) in [
        (401, WebDavError::AuthExpired),
        (403, WebDavError::AuthExpired),
        (500, WebDavError::NetworkUnavailable),
        (503, WebDavError::NetworkUnavailable),
        (302, WebDavError::InvalidResponse),
        (405, WebDavError::InvalidResponse),
        (409, WebDavError::InvalidResponse),
    ] {
        assert_eq!(
            classify_exists_response(&response(status, b"")),
            Err(expected)
        );
    }
    let oversized = vec![0u8; MAX_METADATA_BYTES + 1];
    assert_eq!(
        classify_exists_response(&response(404, &oversized)),
        Err(WebDavError::TooLarge)
    );
}
