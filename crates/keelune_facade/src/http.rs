//! Bounded shared HTTPS transport. Protocol and session decisions remain in Core.
//! Zeroizing covers project-owned request/response buffers, not copies inside
//! ureq, url, http, TLS, or the operating-system verifier.
//! Transport data never crosses Dart, is never persisted here, and cannot enter log sinks.

use std::{
    io::Read,
    sync::Arc,
    time::{Duration, Instant},
};

use keelune_core::{
    HttpError, HttpHeader, HttpMethod, HttpRequest, HttpResponse, SystemErrorDetail, Zeroizing,
};
use ureq::tls::{RootCerts, TlsConfig, TlsProvider};

// Approved ring provider keeps the Android cross-build independent of AWS-LC.
// This provider does not claim post-quantum support.
#[allow(
    deprecated,
    reason = "ring is the approved cross-platform provider; no post-quantum support is claimed"
)]
fn ring_provider() -> Arc<rustls::crypto::CryptoProvider> {
    Arc::new(rustls::crypto::ring::default_provider())
}

pub(crate) fn execute(
    request: HttpRequest,
) -> (Result<HttpResponse, HttpError>, Option<SystemErrorDetail>) {
    #[cfg(target_os = "android")]
    if !crate::android_tls::is_ready() {
        return (Err(HttpError::Unsupported), None);
    }
    perform(request, RootCerts::PlatformVerifier)
}

fn perform(
    request: HttpRequest,
    roots: RootCerts,
) -> (Result<HttpResponse, HttpError>, Option<SystemErrorDetail>) {
    match perform_request(request, roots) {
        Ok(response) => (Ok(response), None),
        Err(Failure(error, detail)) => (Err(error), detail),
    }
}

struct Failure(HttpError, Option<SystemErrorDetail>);

impl From<HttpError> for Failure {
    fn from(error: HttpError) -> Self {
        Self(error, None)
    }
}

fn library_failure(error: ureq::Error, mutating: bool) -> Failure {
    let tls_detail = Some(SystemErrorDetail::new(
        keelune_core::SystemErrorDomain::Tls,
        1,
    ));
    // Only connector/configuration failures with evidence of zero HTTP bytes
    // retain a definitive class for writes. Other phases are conservative.
    let (kind, detail, before_send) = match error {
        ureq::Error::Tls(_) | ureq::Error::Rustls(_) | ureq::Error::TlsRequired => {
            (HttpError::Tls, tls_detail, true)
        }
        ureq::Error::Io(ref error)
            if error
                .get_ref()
                .is_some_and(|inner| inner.is::<rustls::Error>()) =>
        {
            let before_send = error
                .get_ref()
                .and_then(|inner| inner.downcast_ref::<rustls::Error>())
                .is_some_and(|tls| {
                    matches!(
                        tls,
                        rustls::Error::InvalidCertificate(_)
                            | rustls::Error::NoCertificatesPresented
                    )
                });
            (HttpError::Tls, tls_detail, before_send)
        }
        ureq::Error::Timeout(ureq::Timeout::Connect | ureq::Timeout::Resolve) => {
            (HttpError::Timeout, None, true)
        }
        ureq::Error::Timeout(_) => (HttpError::Timeout, None, false),
        ureq::Error::Io(ref error)
            if matches!(
                error.kind(),
                std::io::ErrorKind::TimedOut | std::io::ErrorKind::WouldBlock
            ) =>
        {
            (HttpError::Timeout, None, false)
        }
        ureq::Error::BodyExceedsLimit(_) | ureq::Error::LargeResponseHeader(_, _) => {
            (HttpError::TooLarge, None, false)
        }
        ureq::Error::RequireHttpsOnly(_) => (HttpError::PlaintextDisallowed, None, true),
        ureq::Error::HostNotFound
        | ureq::Error::InvalidProxyUrl
        | ureq::Error::ConnectProxyFailed(_) => (HttpError::Network, None, true),
        ureq::Error::BadUri(_) => (HttpError::InvalidUrl, None, true),
        _ => (HttpError::Network, None, false),
    };
    Failure(
        if mutating && !before_send {
            HttpError::OutcomeUncertain
        } else {
            kind
        },
        detail,
    )
}

fn response_failure(Failure(error, detail): Failure, mutating: bool) -> Failure {
    Failure(
        if mutating {
            HttpError::OutcomeUncertain
        } else {
            error
        },
        detail,
    )
}

fn perform_request(mut request: HttpRequest, roots: RootCerts) -> Result<HttpResponse, Failure> {
    let mut url = secure_url(&request.url)?;
    let deadline =
        Instant::now() + Duration::from_millis(request.total_timeout_ms.clamp(100, 120_000));
    let cap = request
        .max_response_bytes
        .min(keelune_core::MAX_DATABASE_BYTES as u64);
    let may_redirect =
        request.method == HttpMethod::Get && request.body.is_empty() && !request.mutating;
    for hops in 0..=5 {
        let remaining = deadline
            .checked_duration_since(Instant::now())
            .filter(|remaining| !remaining.is_zero())
            .ok_or_else(|| timeout_failure(request.mutating))?;
        let tls = TlsConfig::builder()
            .provider(TlsProvider::Rustls)
            .root_certs(roots.clone())
            .unversioned_rustls_crypto_provider(ring_provider())
            .build();
        let agent = ureq::Agent::config_builder()
            .tls_config(tls)
            .https_only(true)
            .max_redirects(0)
            .http_status_as_error(false)
            .allow_non_standard_methods(true)
            .max_response_header_size(64 * 1024)
            .timeout_global(Some(remaining))
            .timeout_connect(Some(
                Duration::from_millis(request.connect_timeout_ms.clamp(100, 120_000))
                    .min(remaining),
            ))
            .timeout_per_read(Some(remaining))
            .timeout_per_write(Some(remaining))
            .build()
            .new_agent();
        let method = match request.method {
            HttpMethod::Get => "GET",
            HttpMethod::Post => "POST",
            HttpMethod::Put => "PUT",
            HttpMethod::Propfind => "PROPFIND",
        };
        let mut builder = ureq::http::Request::builder()
            .method(method)
            .uri(url.as_str());
        if request.headers.len() > 32 {
            return Err(HttpError::TooLarge.into());
        }
        for header in &request.headers {
            if header.name.len() + header.value.len() > 8 * 1024 {
                return Err(HttpError::TooLarge.into());
            }
            if !header.name.eq_ignore_ascii_case("accept-encoding") {
                builder = builder.header(&header.name, header.value.as_str());
            }
        }
        let outbound = builder
            .header("Accept-Encoding", "identity")
            .body(request.body.as_slice())
            .map_err(|_| HttpError::InvalidUrl)?;
        let mut response = agent
            .run(outbound)
            .map_err(|error| library_failure(error, request.mutating))?;
        let status = response.status().as_u16();
        let headers = allowed_headers(response.headers())
            .map_err(|error| response_failure(error, request.mutating))?;
        if may_redirect
            && matches!(status, 301 | 302 | 303 | 307 | 308)
            && let Some(location) = response.headers().get("location")
        {
            if hops == 5 {
                return Err(HttpError::TooManyRedirects.into());
            }
            let location = location.to_str().map_err(|_| HttpError::InvalidUrl)?;
            let next = url.join(location).map_err(|_| HttpError::InvalidUrl)?;
            let next = secure_url(next.as_str())?;
            if next.origin() != url.origin() {
                request
                    .headers
                    .retain(|header| !header.name.eq_ignore_ascii_case("authorization"));
            }
            url = next;
            continue;
        }
        if let Some(encoding) = response.headers().get("content-encoding")
            && !encoding
                .to_str()
                .is_ok_and(|value| value.eq_ignore_ascii_case("identity"))
        {
            return Err(response_failure(
                HttpError::Unsupported.into(),
                request.mutating,
            ));
        }
        if let Some(length) = response.headers().get("content-length") {
            let length = length
                .to_str()
                .ok()
                .and_then(|value| value.parse::<u64>().ok())
                .ok_or(HttpError::Network)
                .map_err(|error| response_failure(error.into(), request.mutating))?;
            if length > cap {
                return Err(response_failure(
                    HttpError::TooLarge.into(),
                    request.mutating,
                ));
            }
        }
        let mut reader = response.body_mut().with_config().limit(cap).reader();
        // One bounded allocation avoids leaving sensitive copies in old Vec allocations.
        let mut body = Zeroizing::new(Vec::with_capacity(cap as usize));
        let mut chunk = Zeroizing::new([0u8; 8192]);
        loop {
            if Instant::now() >= deadline {
                return Err(timeout_failure(request.mutating));
            }
            let count = reader.read(&mut *chunk).map_err(|error| {
                response_failure(library_failure(error.into(), false), request.mutating)
            })?;
            if count == 0 {
                break;
            }
            body.extend_from_slice(&chunk[..count]);
        }
        return Ok(HttpResponse {
            status,
            headers,
            body,
        });
    }
    Err(HttpError::TooManyRedirects.into())
}

fn timeout_failure(mutating: bool) -> Failure {
    if mutating {
        HttpError::OutcomeUncertain
    } else {
        HttpError::Timeout
    }
    .into()
}

fn allowed_headers(headers: &ureq::http::HeaderMap) -> Result<Vec<HttpHeader>, Failure> {
    let mut allowed = Vec::new();
    for (name, value) in headers {
        if matches!(
            name.as_str(),
            "etag"
                | "content-type"
                | "content-length"
                | "content-encoding"
                | "dropbox-api-result"
                | "retry-after"
                | "location"
                | "www-authenticate"
        ) {
            if allowed.len() == 32 || name.as_str().len() + value.as_bytes().len() > 8 * 1024 {
                return Err(HttpError::TooLarge.into());
            }
            allowed.push(HttpHeader {
                name: name.as_str().to_owned(),
                value: Zeroizing::new(value.to_str().map_err(|_| HttpError::Network)?.to_owned()),
            });
        }
    }
    Ok(allowed)
}

fn secure_url(value: &str) -> Result<url::Url, HttpError> {
    let url = url::Url::parse(value).map_err(|_| HttpError::InvalidUrl)?;
    if url.scheme() != "https" {
        return Err(HttpError::PlaintextDisallowed);
    }
    if url.host_str().is_none() || !url.username().is_empty() || url.password().is_some() {
        return Err(HttpError::InvalidUrl);
    }
    Ok(url)
}

#[cfg(test)]
fn execute_with_roots(
    request: HttpRequest,
    roots: ureq::tls::RootCerts,
) -> (Result<HttpResponse, HttpError>, Option<SystemErrorDetail>) {
    perform(request, roots)
}

#[cfg(test)]
mod tests {
    use super::tls_fixture::{Fixture, body_response};
    use super::*;
    use keelune_core::{HttpMethod, Zeroizing};

    fn roots(fixtures: &[&Fixture]) -> ureq::tls::RootCerts {
        let certificates: Vec<_> = fixtures
            .iter()
            .map(|fixture| ureq::tls::Certificate::from_der(&fixture.root_der).to_owned())
            .collect();
        ureq::tls::RootCerts::new_with_certs(&certificates)
    }

    #[test]
    fn trusted_loopback_https_returns_bytes_and_safe_headers() {
        let fixture = Fixture::new(|_, _| {
            Some(body_response(
                "200 OK",
                &[
                    ("ETag", "\"revision-1\""),
                    ("X-Private", "synthetic-secret"),
                ],
                b"synthetic-body",
            ))
        });
        let (result, detail) = execute_with_roots(request(&fixture.origin), roots(&[&fixture]));
        assert!(result.is_ok(), "trusted HTTPS request must complete");
        let response = result.unwrap_or_else(|_| panic!("trusted HTTPS request failed"));
        assert_eq!(response.status, 200);
        assert!(
            &*response.body == b"synthetic-body",
            "HTTPS body must remain intact"
        );
        assert!(
            response
                .headers
                .iter()
                .any(|header| header.name == "etag" && &*header.value == "\"revision-1\""),
            "ETag must cross the Rust transport seam"
        );
        assert!(
            !response
                .headers
                .iter()
                .any(|header| header.name == "x-private"),
            "unlisted response headers must be discarded"
        );
        assert_eq!(detail, None);
        assert_eq!(fixture.captured_len(), 1);
        let captured = fixture.captured_snapshot();
        assert!(
            captured[0]
                .windows(b"accept-encoding: identity".len())
                .any(|value| value.eq_ignore_ascii_case(b"accept-encoding: identity")),
            "transport must request identity encoding"
        );
    }

    #[test]
    fn tls_rejects_wrong_trust_and_hostname_without_sending_http() {
        let trusted = Fixture::new(|_, _| Some(body_response("200 OK", &[], b"ok")));
        let wrong_name = Fixture::with_san("wrong.example.test", |_, _| {
            Some(body_response("200 OK", &[], b"ok"))
        });
        for (url, certs) in [
            (wrong_name.origin.as_str(), roots(&[&wrong_name])),
            (trusted.origin.as_str(), roots(&[&wrong_name])),
        ] {
            let (result, detail) = execute_with_roots(request(url), certs);
            assert!(
                result == Err(HttpError::Tls),
                "certificate rejection must retain the TLS failure class"
            );
            assert!(
                detail.is_some_and(|value| value.domain == keelune_core::SystemErrorDomain::Tls),
                "TLS diagnostics must contain only a typed domain and number"
            );
        }
        assert!(
            execute(request(&trusted.origin)).0 == Err(HttpError::Tls),
            "production transport must not trust the synthetic root"
        );
        assert_eq!(trusted.captured_len(), 0);
        assert_eq!(wrong_name.captured_len(), 0);
    }

    #[test]
    fn response_budget_accepts_exact_limit_and_rejects_known_or_chunked_overflow() {
        for chunked in [false, true] {
            let fixture = Fixture::new(move |_, _| {
                Some(if chunked {
                    b"HTTP/1.1 200 OK\r\nConnection: close\r\nTransfer-Encoding: chunked\r\n\r\n9\r\n123456789\r\n0\r\n\r\n".to_vec()
                } else {
                    body_response("200 OK", &[], b"123456789")
                })
            });
            let mut input = request(&fixture.origin);
            input.max_response_bytes = 8;
            assert!(
                execute_with_roots(input, roots(&[&fixture])).0 == Err(HttpError::TooLarge),
                "response overflow must report TooLarge before exposing bytes"
            );
        }
        let exact = Fixture::new(|_, _| Some(body_response("200 OK", &[], b"12345678")));
        let mut input = request(&exact.origin);
        input.max_response_bytes = 8;
        assert!(
            execute_with_roots(input, roots(&[&exact])).0.is_ok(),
            "exactly the byte budget must be accepted"
        );
    }

    #[test]
    fn cross_origin_redirect_strips_authorization_and_never_restores_it() {
        let back = Arc::new(std::sync::Mutex::new(String::new()));
        let back_for_handler = back.clone();
        let second = Fixture::new(move |_, _| {
            let target = back_for_handler
                .lock()
                .unwrap_or_else(|_| panic!("fixture target unavailable"));
            Some(format!("HTTP/1.1 302 Found\r\nLocation: {target}\r\nContent-Length: 0\r\nConnection: close\r\n\r\n").into_bytes())
        });
        let onward = second.origin.clone();
        let first = Fixture::new(move |index, _| {
            Some(if index == 0 {
                format!("HTTP/1.1 302 Found\r\nLocation: {onward}\r\nContent-Length: 0\r\nConnection: close\r\n\r\n").into_bytes()
            } else {
                body_response("200 OK", &[], b"ok")
            })
        });
        *back
            .lock()
            .unwrap_or_else(|_| panic!("fixture target unavailable")) = first.origin.clone();
        let mut input = request(&first.origin);
        input.headers.push(HttpHeader {
            name: "Authorization".to_owned(),
            value: Zeroizing::new("Bearer synthetic-token".to_owned()),
        });
        let result = execute_with_roots(input, roots(&[&first, &second])).0;
        assert!(
            result.is_ok_and(|response| response.status == 200),
            "safe GET redirects must complete"
        );
        assert_eq!(first.captured_len(), 2);
        assert_eq!(second.captured_len(), 1);
        let first_requests = first.captured_snapshot();
        let second_requests = second.captured_snapshot();
        let has_auth = |request: &[u8]| {
            request
                .windows(b"authorization:".len())
                .any(|header| header.eq_ignore_ascii_case(b"authorization:"))
        };
        assert!(
            has_auth(&first_requests[0]),
            "initial request must carry its authorization"
        );
        assert!(
            !has_auth(&second_requests[0]),
            "cross-origin request must not carry authorization"
        );
        assert!(
            !has_auth(&first_requests[1]),
            "redirecting back must not restore authorization"
        );
    }

    #[test]
    fn redirect_downgrade_and_sixth_hop_are_rejected() {
        let downgrade = Fixture::new(|_, _| {
            Some(body_response(
                "302 Found",
                &[("Location", "http://192.168.1.1/private")],
                b"",
            ))
        });
        assert!(
            execute_with_roots(request(&downgrade.origin), roots(&[&downgrade])).0
                == Err(HttpError::PlaintextDisallowed),
            "HTTPS redirect must not downgrade to plaintext LAN HTTP"
        );
        assert_eq!(downgrade.captured_len(), 1);
        let looping =
            Fixture::new(|_, _| Some(body_response("302 Found", &[("Location", "/again")], b"")));
        assert!(
            execute_with_roots(request(&looping.origin), roots(&[&looping])).0
                == Err(HttpError::TooManyRedirects),
            "sixth redirect must be rejected"
        );
        assert_eq!(looping.captured_len(), 6);
    }

    #[test]
    fn post_form_and_other_body_or_write_requests_do_not_follow_redirects() {
        let target =
            Fixture::new(|_, _| panic!("sensitive redirected request must not reach target"));
        for status in [302, 307] {
            for (method, body, mutating) in [
                (
                    HttpMethod::Post,
                    b"code=synthetic&refresh_token=synthetic".as_slice(),
                    false,
                ),
                (HttpMethod::Put, b"synthetic-ciphertext".as_slice(), true),
                (HttpMethod::Propfind, b"".as_slice(), false),
                (HttpMethod::Get, b"synthetic-body".as_slice(), false),
                (HttpMethod::Get, b"".as_slice(), true),
            ] {
                let destination = target.origin.clone();
                let source = Fixture::new(move |_, _| {
                    Some(format!("HTTP/1.1 {status} Redirect\r\nLocation: {destination}\r\nContent-Length: 0\r\nConnection: close\r\n\r\n").into_bytes())
                });
                let mut input = request(&source.origin);
                input.method = method;
                input.body = Zeroizing::new(body.to_vec());
                input.mutating = mutating;
                let result = execute_with_roots(input, roots(&[&source, &target])).0;
                assert!(
                    result.is_ok_and(|response| response.status == status),
                    "body or mutating request must return original redirect to Core"
                );
                assert_eq!(source.captured_len(), 1);
            }
        }
        assert_eq!(target.captured_len(), 0);
    }

    #[test]
    fn total_deadline_spans_redirects_and_mutating_disconnect_is_uncertain() {
        let slow = Fixture::new(|_, _| {
            std::thread::sleep(Duration::from_millis(70));
            Some(body_response("302 Found", &[("Location", "/again")], b""))
        });
        let mut input = request(&slow.origin);
        input.total_timeout_ms = 100;
        let started = Instant::now();
        assert!(
            execute_with_roots(input, roots(&[&slow])).0 == Err(HttpError::Timeout),
            "one total deadline must include every redirect"
        );
        assert!(
            started.elapsed() < Duration::from_secs(1),
            "request deadline must stay bounded"
        );
        let disconnected = Fixture::new(|_, _| None);
        let mut input = request(&disconnected.origin);
        input.method = HttpMethod::Put;
        input.body = Zeroizing::new(b"synthetic-ciphertext".to_vec());
        input.mutating = true;
        assert!(
            execute_with_roots(input, roots(&[&disconnected])).0
                == Err(HttpError::OutcomeUncertain),
            "disconnect after a mutating send must not be reported as unwritten"
        );
        assert_eq!(disconnected.captured_len(), 1);
    }

    #[test]
    fn response_header_encoding_and_http_status_contracts_are_bounded() {
        for oversized_field in [false, true] {
            let fixture = Fixture::new(move |_, _| {
                let mut reply =
                    b"HTTP/1.1 200 OK\r\nConnection: close\r\nContent-Length: 0\r\n".to_vec();
                if oversized_field {
                    reply.extend_from_slice(b"ETag: ");
                    reply.extend_from_slice(&vec![b'x'; 8192]);
                    reply.extend_from_slice(b"\r\n");
                } else {
                    for _ in 0..33 {
                        reply.extend_from_slice(b"ETag: synthetic\r\n");
                    }
                }
                reply.extend_from_slice(b"\r\n");
                Some(reply)
            });
            assert!(
                execute_with_roots(request(&fixture.origin), roots(&[&fixture])).0
                    == Err(HttpError::TooLarge),
                "retained headers must obey count and field budgets"
            );
        }
        let encoded = Fixture::new(|_, _| {
            Some(body_response(
                "200 OK",
                &[("Content-Encoding", "gzip")],
                b"not-compressed-synthetic",
            ))
        });
        assert!(
            execute_with_roots(request(&encoded.origin), roots(&[&encoded])).0
                == Err(HttpError::Unsupported),
            "unexpected body encoding must not be silently decoded"
        );
        for status in [
            "401 Unauthorized",
            "412 Precondition Failed",
            "500 Server Error",
        ] {
            let fixture = Fixture::new(move |_, _| {
                Some(body_response(status, &[], b"synthetic-status-body"))
            });
            let result = execute_with_roots(request(&fixture.origin), roots(&[&fixture])).0;
            assert!(
                result.is_ok_and(|response| response.status >= 400
                    && &*response.body == b"synthetic-status-body"),
                "HTTP failure status and bounded body must remain facts for Core"
            );
        }
        assert!(
            execute(request("https://user:synthetic@example.test/private")).0
                == Err(HttpError::InvalidUrl),
            "URL user information must be rejected before transport"
        );
    }

    #[test]
    fn transport_dependency_logging_is_disabled_at_compile_time() {
        assert_eq!(log::STATIC_MAX_LEVEL, log::LevelFilter::Off);
    }

    #[test]
    fn failed_mutating_response_never_claims_that_nothing_was_written() {
        for response in [
            b"HTTP/1.1 200 OK\r\nContent-Length: 9\r\nConnection: close\r\n\r\n123456789".as_slice(),
            b"HTTP/1.1 200 OK\r\nContent-Length: 0\r\nContent-Encoding: gzip\r\nConnection: close\r\n\r\n".as_slice(),
            b"HTTP/1.1 200 OK\r\nTransfer-Encoding: chunked\r\nConnection: close\r\n\r\n9\r\n123456789\r\n0\r\n\r\n".as_slice(),
            b"HTTP/1.1 200 OK\r\nContent-Length: 10\r\nConnection: close\r\n\r\nshort".as_slice(),
        ] {
            let response = response.to_vec();
            let fixture = Fixture::new(move |_, _| Some(response.clone()));
            let mut input = request(&fixture.origin);
            input.method = HttpMethod::Put;
            input.body = Zeroizing::new(b"synthetic-ciphertext".to_vec());
            input.mutating = true;
            input.max_response_bytes = 8;
            assert!(execute_with_roots(input, roots(&[&fixture])).0 == Err(HttpError::OutcomeUncertain), "failed response after a write must retain outcome uncertainty");
            assert_eq!(fixture.captured_len(), 1);
        }
        let wrong_name = Fixture::with_san("wrong.example.test", |_, _| {
            panic!("TLS handshake failure must not send HTTP")
        });
        let mut input = request(&wrong_name.origin);
        input.mutating = true;
        assert!(
            execute_with_roots(input, roots(&[&wrong_name])).0 == Err(HttpError::Tls),
            "proven TLS handshake failure must retain its original class"
        );
        assert_eq!(wrong_name.captured_len(), 0);
        assert!(
            library_failure(ureq::Error::HostNotFound, true).0 == HttpError::Network,
            "proven DNS failure occurs before a mutating send"
        );
    }

    fn request(url: &str) -> HttpRequest {
        HttpRequest {
            method: HttpMethod::Get,
            url: Zeroizing::new(url.to_owned()),
            headers: Vec::new(),
            body: Zeroizing::new(Vec::new()),
            max_response_bytes: 1024,
            mutating: false,
            connect_timeout_ms: 1_000,
            total_timeout_ms: 2_000,
        }
    }

    #[test]
    fn plaintext_is_rejected_before_transport_even_on_lan() {
        for url in ["http://127.0.0.1/private", "http://192.168.1.1/private"] {
            assert!(
                execute(request(url)).0 == Err(HttpError::PlaintextDisallowed),
                "plaintext HTTP must be rejected before opening a connection"
            );
        }
    }
}
// Test-only helper for crates/keelune_facade/src/http.rs.
// Generated keys and request/response bytes must never be logged.
#[cfg(test)]
mod tls_fixture {
    use std::io::{self, Read, Write};
    use std::net::{Shutdown, TcpListener, TcpStream};
    use std::sync::atomic::{AtomicBool, Ordering};
    use std::sync::{Arc, Mutex, MutexGuard, mpsc};
    use std::thread::{self, JoinHandle};
    use std::time::{Duration, Instant};

    use keelune_core::Zeroizing;
    use rcgen::{
        BasicConstraints, CertificateParams, ExtendedKeyUsagePurpose, IsCa, Issuer, KeyPair,
        KeyUsagePurpose,
    };
    use rustls::pki_types::PrivatePkcs8KeyDer;

    const IO_TIMEOUT: Duration = Duration::from_millis(250);
    const REQUEST_TIMEOUT: Duration = Duration::from_secs(2);
    const RESPONSE_TIMEOUT: Duration = Duration::from_secs(2);
    const DROP_TIMEOUT: Duration = Duration::from_secs(2);
    const ACCEPT_PAUSE: Duration = Duration::from_millis(5);
    const MAX_HEADER_BYTES: usize = 64 * 1024;
    const MAX_REQUEST_BYTES: usize = 2 * 1024 * 1024;

    type CapturedRequests = Arc<Mutex<Vec<Zeroizing<Vec<u8>>>>>;
    type ActiveSocket = Arc<Mutex<Option<TcpStream>>>;

    // Intentionally no Debug implementation: captured bytes can contain credentials.
    pub(super) struct Fixture {
        pub(super) origin: String,
        pub(super) root_der: Vec<u8>,
        captured_requests: CapturedRequests,
        stop: Arc<AtomicBool>,
        active_socket: ActiveSocket,
        finished: mpsc::Receiver<()>,
        worker: Option<JoinHandle<()>>,
    }

    impl Fixture {
        pub(super) fn new<F>(handler: F) -> Self
        where
            F: Fn(usize, &[u8]) -> Option<Vec<u8>> + Send + 'static,
        {
            Self::with_san("127.0.0.1", handler)
        }

        // The URL always uses 127.0.0.1. A different SAN tests hostname rejection.
        pub(super) fn with_san<F>(san: &str, handler: F) -> Self
        where
            F: Fn(usize, &[u8]) -> Option<Vec<u8>> + Send + 'static,
        {
            let (root_der, config) = server_config(san);
            let listener = TcpListener::bind((std::net::Ipv4Addr::LOCALHOST, 0))
                .unwrap_or_else(|_| panic!("cannot bind synthetic TLS listener"));
            let address = listener
                .local_addr()
                .unwrap_or_else(|_| panic!("cannot read synthetic TLS address"));
            listener
                .set_nonblocking(true)
                .unwrap_or_else(|_| panic!("cannot configure synthetic TLS listener"));

            let captured_requests = Arc::new(Mutex::new(Vec::new()));
            let stop = Arc::new(AtomicBool::new(false));
            let active_socket = Arc::new(Mutex::new(None));
            let (finished_tx, finished) = mpsc::channel();
            let captured_for_worker = Arc::clone(&captured_requests);
            let stop_for_worker = Arc::clone(&stop);
            let socket_for_worker = Arc::clone(&active_socket);
            let worker = thread::Builder::new()
                .name("synthetic-tls-fixture".to_owned())
                .spawn(move || {
                    while !stop_for_worker.load(Ordering::Acquire) {
                        match listener.accept() {
                            Ok((socket, _)) => {
                                serve_connection(
                                    socket,
                                    &config,
                                    &captured_for_worker,
                                    &stop_for_worker,
                                    &socket_for_worker,
                                    &handler,
                                );
                            }
                            Err(error) if error.kind() == io::ErrorKind::WouldBlock => {
                                thread::sleep(ACCEPT_PAUSE);
                            }
                            Err(_) => break,
                        }
                    }
                    let _ = finished_tx.send(());
                })
                .unwrap_or_else(|_| panic!("cannot start synthetic TLS worker"));

            Self {
                origin: format!("https://{address}"),
                root_der,
                captured_requests,
                stop,
                active_socket,
                finished,
                worker: Some(worker),
            }
        }

        pub(super) fn captured_len(&self) -> usize {
            lock(&self.captured_requests).len()
        }

        // Returned copies remain zeroizing. Do not use assert_eq! on these bytes.
        pub(super) fn captured_snapshot(&self) -> Vec<Zeroizing<Vec<u8>>> {
            lock(&self.captured_requests)
                .iter()
                .map(|request| Zeroizing::new(request.to_vec()))
                .collect()
        }
    }

    impl Drop for Fixture {
        fn drop(&mut self) {
            self.stop.store(true, Ordering::Release);
            if let Some(socket) = lock(&self.active_socket).take() {
                let _ = socket.shutdown(Shutdown::Both);
            }
            // Drop never blocks indefinitely, including when a caller's handler stalls.
            // Ordinary handlers terminate and are joined; a handler that exceeds this
            // budget is detached because Rust cannot forcibly stop a user closure.
            match self.finished.recv_timeout(DROP_TIMEOUT) {
                Ok(()) | Err(mpsc::RecvTimeoutError::Disconnected) => {
                    if let Some(worker) = self.worker.take() {
                        let _ = worker.join();
                    }
                }
                Err(mpsc::RecvTimeoutError::Timeout) => {
                    let _ = self.worker.take();
                }
            }
        }
    }

    fn server_config(san: &str) -> (Vec<u8>, Arc<rustls::ServerConfig>) {
        let mut ca_params = CertificateParams::new(Vec::<String>::new())
            .unwrap_or_else(|_| panic!("cannot construct synthetic CA parameters"));
        ca_params.is_ca = IsCa::Ca(BasicConstraints::Unconstrained);
        ca_params.key_usages = vec![
            KeyUsagePurpose::KeyCertSign,
            KeyUsagePurpose::DigitalSignature,
        ];
        let ca_key =
            KeyPair::generate().unwrap_or_else(|_| panic!("cannot generate synthetic CA key"));
        let ca = ca_params
            .self_signed(&ca_key)
            .unwrap_or_else(|_| panic!("cannot sign synthetic CA certificate"));
        let root_der = ca.der().to_vec();
        let issuer = Issuer::new(ca_params, ca_key);

        let mut leaf_params = CertificateParams::new(vec![san.to_owned()])
            .unwrap_or_else(|_| panic!("cannot construct synthetic leaf parameters"));
        leaf_params.use_authority_key_identifier_extension = true;
        leaf_params.key_usages = vec![KeyUsagePurpose::DigitalSignature];
        leaf_params.extended_key_usages = vec![ExtendedKeyUsagePurpose::ServerAuth];
        let leaf_key =
            KeyPair::generate().unwrap_or_else(|_| panic!("cannot generate synthetic leaf key"));
        let leaf = leaf_params
            .signed_by(&leaf_key, &issuer)
            .unwrap_or_else(|_| panic!("cannot sign synthetic leaf certificate"));

        let provider = super::ring_provider();
        let builder = rustls::ServerConfig::builder_with_provider(provider)
            .with_safe_default_protocol_versions()
            .unwrap_or_else(|_| panic!("cannot configure synthetic TLS versions"));
        let config = builder
            .with_no_client_auth()
            .with_single_cert(
                vec![leaf.der().clone()],
                PrivatePkcs8KeyDer::from(leaf_key.serialize_der()).into(),
            )
            .unwrap_or_else(|_| panic!("cannot configure synthetic TLS certificate"));
        (root_der, Arc::new(config))
    }

    fn serve_connection<F>(
        socket: TcpStream,
        config: &Arc<rustls::ServerConfig>,
        captured: &CapturedRequests,
        stop: &AtomicBool,
        active: &ActiveSocket,
        handler: &F,
    ) where
        F: Fn(usize, &[u8]) -> Option<Vec<u8>>,
    {
        if socket.set_nonblocking(false).is_err()
            || socket.set_read_timeout(Some(IO_TIMEOUT)).is_err()
            || socket.set_write_timeout(Some(IO_TIMEOUT)).is_err()
        {
            return;
        }
        let socket_for_shutdown = match socket.try_clone() {
            Ok(socket) => socket,
            Err(_) => return,
        };
        *lock(active) = Some(socket_for_shutdown);
        if stop.load(Ordering::Acquire) {
            let _ = socket.shutdown(Shutdown::Both);
            let _ = lock(active).take();
            return;
        }

        if let Ok(connection) = rustls::ServerConnection::new(Arc::clone(config)) {
            let mut stream = rustls::StreamOwned::new(connection, socket);
            // Expected TLS failures (unknown CA / wrong SAN) close this connection.
            // The listener remains available for later requests.
            if let Ok(request) = read_request(&mut stream, stop) {
                let index = {
                    let mut requests = lock(captured);
                    let index = requests.len();
                    requests.push(Zeroizing::new(request.to_vec()));
                    index
                };
                if !stop.load(Ordering::Acquire)
                    && let Some(response) = handler(index, &request)
                {
                    let response = Zeroizing::new(response);
                    let _ = write_response(&mut stream, &response, stop);
                }
            }
            // None, incomplete requests and completed responses all close the socket.
            let _ = stream.sock.shutdown(Shutdown::Both);
        }
        let _ = lock(active).take();
    }

    fn read_request<S: Read>(stream: &mut S, stop: &AtomicBool) -> io::Result<Zeroizing<Vec<u8>>> {
        let deadline = Instant::now() + REQUEST_TIMEOUT;
        let mut request = Zeroizing::new(Vec::new());
        let mut buffer = Zeroizing::new([0_u8; 8192]);
        let mut expected_bytes = None;
        loop {
            if stop.load(Ordering::Acquire) || Instant::now() >= deadline {
                return Err(io::Error::new(
                    io::ErrorKind::TimedOut,
                    "fixture request timeout",
                ));
            }
            let read_limit = expected_bytes
                .map(|expected: usize| expected.saturating_sub(request.len()))
                .unwrap_or(buffer.len())
                .min(buffer.len());
            if read_limit == 0 {
                return Ok(request);
            }
            let count = stream.read(&mut buffer[..read_limit])?;
            if count == 0 {
                return Err(io::Error::new(
                    io::ErrorKind::UnexpectedEof,
                    "incomplete fixture request",
                ));
            }
            request.extend_from_slice(&buffer[..count]);
            if request.len() > MAX_REQUEST_BYTES {
                return Err(invalid_request());
            }
            if expected_bytes.is_none() {
                if let Some(end) = request.windows(4).position(|bytes| bytes == b"\r\n\r\n") {
                    let header_bytes = end + 4;
                    if header_bytes > MAX_HEADER_BYTES {
                        return Err(invalid_request());
                    }
                    let body_bytes = content_length(&request[..end])?;
                    let expected = header_bytes
                        .checked_add(body_bytes)
                        .filter(|bytes| *bytes <= MAX_REQUEST_BYTES)
                        .ok_or_else(invalid_request)?;
                    if request.len() > expected {
                        return Err(invalid_request());
                    }
                    expected_bytes = Some(expected);
                } else if request.len() > MAX_HEADER_BYTES {
                    return Err(invalid_request());
                }
            }
        }
    }

    fn write_response<S: Write>(
        stream: &mut S,
        response: &[u8],
        stop: &AtomicBool,
    ) -> io::Result<()> {
        let deadline = Instant::now() + RESPONSE_TIMEOUT;
        for chunk in response.chunks(8192) {
            if stop.load(Ordering::Acquire) || Instant::now() >= deadline {
                return Err(io::Error::new(
                    io::ErrorKind::TimedOut,
                    "fixture response timeout",
                ));
            }
            stream.write_all(chunk)?;
        }
        if stop.load(Ordering::Acquire) || Instant::now() >= deadline {
            return Err(io::Error::new(
                io::ErrorKind::TimedOut,
                "fixture response timeout",
            ));
        }
        stream.flush()
    }

    fn content_length(headers: &[u8]) -> io::Result<usize> {
        let mut length = None;
        for line in headers.split(|byte| *byte == b'\n').skip(1) {
            let Some(colon) = line.iter().position(|byte| *byte == b':') else {
                return Err(invalid_request());
            };
            let name = &line[..colon];
            if name.eq_ignore_ascii_case(b"transfer-encoding") {
                // This fixture deliberately reads only Content-Length request bodies.
                return Err(invalid_request());
            }
            if name.eq_ignore_ascii_case(b"content-length") {
                let value = trim_ascii(&line[colon + 1..]);
                if value.is_empty() || !value.iter().all(u8::is_ascii_digit) {
                    return Err(invalid_request());
                }
                let parsed = value.iter().try_fold(0_usize, |result, byte| {
                    result
                        .checked_mul(10)?
                        .checked_add(usize::from(byte - b'0'))
                });
                let parsed = parsed.ok_or_else(invalid_request)?;
                if length.is_some_and(|length| length != parsed) {
                    return Err(invalid_request());
                }
                length = Some(parsed);
            }
        }
        Ok(length.unwrap_or(0))
    }

    fn trim_ascii(mut bytes: &[u8]) -> &[u8] {
        while bytes.first().is_some_and(u8::is_ascii_whitespace) {
            bytes = &bytes[1..];
        }
        while bytes.last().is_some_and(u8::is_ascii_whitespace) {
            bytes = &bytes[..bytes.len() - 1];
        }
        bytes
    }

    fn invalid_request() -> io::Error {
        io::Error::new(
            io::ErrorKind::InvalidData,
            "invalid fixture request framing",
        )
    }

    fn lock<T>(mutex: &Mutex<T>) -> MutexGuard<'_, T> {
        mutex
            .lock()
            .unwrap_or_else(|poisoned| poisoned.into_inner())
    }

    // Headers are static to prevent accidental formatting of captured secrets.
    // For chunked or deliberately malformed replies, return raw bytes from handler.
    pub(super) fn body_response(
        status: &'static str,
        headers: &[(&'static str, &'static str)],
        body: &[u8],
    ) -> Vec<u8> {
        let mut response = format!(
            "HTTP/1.1 {status}\r\nConnection: close\r\nContent-Length: {}\r\n",
            body.len()
        )
        .into_bytes();
        for (name, value) in headers {
            response.extend_from_slice(name.as_bytes());
            response.extend_from_slice(b": ");
            response.extend_from_slice(value.as_bytes());
            response.extend_from_slice(b"\r\n");
        }
        response.extend_from_slice(b"\r\n");
        response.extend_from_slice(body);
        response
    }
}
