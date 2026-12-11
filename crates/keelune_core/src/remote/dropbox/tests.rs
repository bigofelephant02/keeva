use super::*;
use crate::http::HttpMethod;

fn connection() -> ConnectionRecord {
    ConnectionRecord {
        connection_id: "synthetic-dropbox".into(),
        kind: ConnectionKind::Dropbox,
        display_name: "Synthetic Dropbox".into(),
        webdav_base_url: None,
        dropbox_account_id: Some("synthetic-account".into()),
        keychain_account: "remote-connection-v1:synthetic-dropbox".into(),
    }
}

fn secret() -> DropboxSecret {
    DropboxSecret {
        access_token: Zeroizing::new("synthetic-access".into()),
        refresh_token: Zeroizing::new("synthetic-refresh".into()),
        expires_at_ms: 60_000,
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

#[test]
fn create_upload_receipt_preserves_file_identity_path_and_revision() {
    let created = parse_upload_create(response(
        200,
        br#"{"id":"id:synthetic-created","path_display":"/Team/Synthetic.kdbx","rev":"synthetic-revision"}"#,
    ))
    .expect("successful creation receipt must provide validated file metadata");
    assert!(
        created.file_id == "id:synthetic-created"
            && created.path_display == "/Team/Synthetic.kdbx"
            && created.rev == RemoteVersion("synthetic-revision".into()),
        "creation must preserve stable file identity, display path and exact remote revision"
    );
    let debug = format!("{created:?}");
    assert!(
        !debug.contains("synthetic-created")
            && !debug.contains("/Team/")
            && !debug.contains("synthetic-revision"),
        "creation receipt Debug must redact remote metadata"
    );
    let lower = parse_upload_create(response(
        201,
        br#"{"id":"id:synthetic-lower","path_lower":"/team/synthetic.kdbx","rev":"synthetic-lower-revision"}"#,
    ))
    .unwrap();
    assert!(
        lower.path_display == "/team/synthetic.kdbx",
        "lower path metadata must remain available when display path is absent"
    );
}

#[test]
fn create_upload_receipt_rejects_conflicts_and_unvalidated_success() {
    use super::super::RemoteWriteError as WriteError;
    assert!(
        matches!(
            parse_upload_create(response(
                409,
                br#"{"error":{".tag":"path","reason":{".tag":"conflict"}}}"#
            )),
            Err(WriteError::Conflict)
        ),
        "a same-name conflict must never become a successful creation"
    );
    for status in [401, 403] {
        assert!(
            matches!(
                parse_upload_create(response(status, b"")),
                Err(WriteError::Failed(RemoteError::AuthExpired))
            ),
            "expired authorization must fail the creation receipt"
        );
    }
    for status in [500, 503, 599] {
        assert!(
            matches!(
                parse_upload_create(response(status, b"")),
                Err(WriteError::OutcomeUncertain)
            ),
            "a server error after a write must retain an uncertain outcome"
        );
    }
    for status in [300, 400, 404, 429, 600] {
        assert!(
            matches!(
                parse_upload_create(response(status, b"")),
                Err(WriteError::Failed(_))
            ),
            "other unsuccessful responses must be explicit failures"
        );
    }
    for body in [
        b"".as_slice(),
        br#"{}"#,
        br#"{"id":"synthetic-invalid","path_display":"/Synthetic.kdbx","rev":"synthetic-revision"}"#,
        br#"{"id":"id:synthetic","path_display":"/Synthetic.kdbx","rev":""}"#,
        br#"{"id":"id:synthetic","path_display":"/Synthetic.kdbx","rev":"invalid\nrevision"}"#,
        br#"{"id":"id:synthetic","rev":"synthetic-revision"}"#,
        br#"{"id":"id:synthetic","path_display":"","rev":"synthetic-revision"}"#,
        br#"{"id":"id:synthetic","path_display":"/","rev":"synthetic-revision"}"#,
        br#"{"id":"id:synthetic","path_display":"/team/","rev":"synthetic-revision"}"#,
        br#"{"id":"id:synthetic","path_display":"/team/../Synthetic.kdbx","rev":"synthetic-revision"}"#,
        br#"{"id":"id:synthetic","path_display":"relative.kdbx","rev":"synthetic-revision"}"#,
    ] {
        assert!(
            matches!(
                parse_upload_create(response(200, body)),
                Err(WriteError::Failed(RemoteError::InvalidResponse))
            ),
            "a successful status without validated file metadata must not become success"
        );
    }
    assert!(
        matches!(
            parse_upload_create(response(409, b"not-json")),
            Err(WriteError::Failed(RemoteError::InvalidResponse))
        ),
        "an invalid conflict receipt must not pretend to prove a same-name conflict"
    );
    assert!(
        matches!(
            parse_upload_create(response(
                409,
                br#"{"error":{".tag":"path","reason":{".tag":"not_found"}}}"#
            )),
            Err(WriteError::Failed(RemoteError::Unsupported))
        ),
        "a different Dropbox path error must not become a same-name conflict"
    );
    let oversized = vec![0; MAX_METADATA_BYTES + 1];
    assert!(
        matches!(
            parse_upload_create(response(200, &oversized)),
            Err(WriteError::Failed(RemoteError::TooLarge))
        ),
        "creation receipt metadata must stay within its shared byte limit"
    );
    assert!(
        matches!(
            parse_upload_create(response(503, &oversized)),
            Err(WriteError::OutcomeUncertain)
        ),
        "bounded parsing must not erase uncertainty after a server write failure"
    );
}

#[test]
fn create_upload_requires_non_overwrite_mode_and_valid_input() {
    let request = upload_create_request(
        &connection(),
        &secret(),
        "/team/Synthetic.kdbx",
        Zeroizing::new(vec![1, 2, 3]),
    )
    .expect("safe new vault upload must produce a conditional request");
    let arg: serde_json::Value =
        serde_json::from_str(header(&request, "Dropbox-API-Arg").unwrap()).unwrap();
    assert!(
        request.method == HttpMethod::Post
            && request.url.as_str() == "https://content.dropboxapi.com/2/files/upload"
            && request.mutating
            && request.body.as_slice() == [1, 2, 3]
            && header(&request, "Content-Type") == Some("application/octet-stream")
            && header(&request, "Accept-Encoding") == Some("identity")
            && header(&request, "Authorization").is_some()
            && arg["path"] == "/team/Synthetic.kdbx"
            && arg["mode"] == "add"
            && arg["autorename"] == false
            && arg["strict_conflict"] == true,
        "creation must send candidate bytes with add mode and reject overwrite or automatic rename"
    );
    assert!(
        request.max_response_bytes == MAX_METADATA_BYTES as u64
            && request.connect_timeout_ms == 10_000
            && request.total_timeout_ms == 120_000,
        "creation request must carry bounded metadata and whole-request budgets"
    );
    for path in [
        "",
        "/",
        "relative",
        "//team/file.kdbx",
        "/team/../file.kdbx",
        "/team/",
    ] {
        assert!(
            matches!(
                upload_create_request(&connection(), &secret(), path, Zeroizing::new(vec![1])),
                Err(RemoteError::InvalidPath)
            ),
            "creation upload must target a valid file path instead of a directory"
        );
    }
    let mut invalid_connection = connection();
    invalid_connection.kind = ConnectionKind::WebDav;
    assert!(
        matches!(
            upload_create_request(
                &invalid_connection,
                &secret(),
                "/Synthetic.kdbx",
                Zeroizing::new(vec![1])
            ),
            Err(RemoteError::InvalidConnection)
        ),
        "creation upload must reject another provider's connection"
    );
    let mut invalid_secret = secret();
    invalid_secret.access_token = Zeroizing::new("invalid\ntoken".into());
    assert!(
        matches!(
            upload_create_request(
                &connection(),
                &invalid_secret,
                "/Synthetic.kdbx",
                Zeroizing::new(vec![1])
            ),
            Err(RemoteError::AuthExpired)
        ),
        "creation upload must reject an unsafe access token"
    );
    assert!(
        matches!(
            upload_create_request(
                &connection(),
                &secret(),
                "/Synthetic.kdbx",
                Zeroizing::new(vec![0; crate::kdbx::MAX_DATABASE_BYTES + 1])
            ),
            Err(RemoteError::TooLarge)
        ),
        "creation upload must reject a database above the shared size limit"
    );
}

#[test]
fn create_vault_path_normalizes_folder_and_rejects_unsafe_names() {
    let (path, file_name) = join_vault_path("/team/", "  Synthetic.KDBX  ")
        .expect("safe new vault name must join the selected directory");
    assert!(
        path == "/team/Synthetic.KDBX" && file_name == "Synthetic.KDBX",
        "existing database suffix must remain single and unchanged"
    );
    let (path, file_name) = join_vault_path("/", "保险库").unwrap();
    assert!(
        path == "/保险库.kdbx" && file_name == "保险库.kdbx",
        "root directory must retain the Unicode filename"
    );
    for name in ["", "  ", ".", "..", "vault..old", "a/b", "a\\b", "a\nb"] {
        assert!(
            matches!(
                join_vault_path("/team", name),
                Err(RemoteError::InvalidPath)
            ),
            "unsafe new vault name must fail before any request"
        );
    }
    for name in ["a".repeat(251), "界".repeat(84)] {
        assert!(
            matches!(
                join_vault_path("/team", &name),
                Err(RemoteError::InvalidPath)
            ),
            "the completed database filename must fit its byte limit"
        );
    }
    for folder in ["relative", "//team", "/team/../other", "/team\\other"] {
        assert!(
            matches!(
                join_vault_path(folder, "Synthetic"),
                Err(RemoteError::InvalidPath)
            ),
            "selected directory must be a valid absolute Dropbox path"
        );
    }
}
