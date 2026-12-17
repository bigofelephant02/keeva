//! Bounded single-hop HTTPS wire transport adapter.
//! Protocol, HTTPS, redirect, allowlist, budget, and uncertainty policies remain in Core.
//! Zeroizing covers project-owned request/response buffers, not copies inside
//! ureq, http, TLS, or the operating-system verifier.
//! Transport data never crosses Dart, is never persisted here, and cannot enter log sinks.

use std::{
    io::Read,
    sync::{Arc, Mutex, OnceLock},
    time::Instant,
};

use keeva_core::{
    SystemErrorDetail, SystemErrorDomain, Zeroizing,
    http::{
        HttpError, HttpMethod, HttpTransport, HttpWireBody, HttpWireFailure, HttpWireRequest,
        HttpWireResponse,
    },
};
use ureq::tls::{RootCerts, TlsConfig, TlsProvider};

const MAX_RESPONSE_HEADER_BLOCK_BYTES: usize = 64 * 1024;

type RawHeader = (String, Zeroizing<Vec<u8>>);

// Approved ring provider keeps the Android cross-build independent of AWS-LC.
// This provider does not claim post-quantum support.
#[allow(
    deprecated,
    reason = "ring is the approved cross-platform provider; no post-quantum support is claimed"
)]
fn ring_provider() -> Arc<rustls::crypto::CryptoProvider> {
    Arc::new(rustls::crypto::ring::default_provider())
}

/// Pooled single-hop HTTPS wire transport backed by `ureq` and `rustls`.
pub(crate) struct UreqTransport {
    roots: RootCerts,
    use_system_proxy: bool,
    #[cfg(test)]
    forced_proxy: Option<ureq::Proxy>,
    direct: ureq::Agent,
    proxied: Mutex<Option<(ureq::Proxy, ureq::Agent)>>,
    #[cfg(target_os = "android")]
    uses_platform_verifier: bool,
}

impl UreqTransport {
    fn new(roots: RootCerts, use_system_proxy: bool) -> Self {
        #[cfg(target_os = "android")]
        let uses_platform_verifier = matches!(roots, RootCerts::PlatformVerifier);
        let direct = build_agent(roots.clone(), None);
        Self {
            roots,
            use_system_proxy,
            #[cfg(test)]
            forced_proxy: None,
            direct,
            proxied: Mutex::new(None),
            #[cfg(target_os = "android")]
            uses_platform_verifier,
        }
    }

    #[cfg(test)]
    fn with_roots(roots: RootCerts) -> Self {
        Self::new(roots, false)
    }

    #[cfg(test)]
    fn with_roots_and_proxy(roots: RootCerts, proxy: Option<ureq::Proxy>) -> Self {
        let mut transport = Self::new(roots, false);
        transport.forced_proxy = proxy;
        transport
    }

    fn resolve_proxy(&self, url: &str) -> Option<ureq::Proxy> {
        #[cfg(test)]
        if let Some(proxy) = self.forced_proxy.as_ref() {
            return Some(proxy.clone());
        }
        if !self.use_system_proxy {
            return None;
        }
        ureq::Proxy::try_from_env().or_else(|| crate::proxy::resolve_system_proxy(url))
    }

    fn agent_for(&self, url: &str) -> ureq::Agent {
        let Some(proxy) = self.resolve_proxy(url) else {
            return self.direct.clone();
        };
        let mut guard = self
            .proxied
            .lock()
            .unwrap_or_else(|poisoned| poisoned.into_inner());
        if let Some((cached_proxy, agent)) = guard.as_ref()
            && *cached_proxy == proxy
        {
            return agent.clone();
        }
        let agent = build_agent(self.roots.clone(), Some(proxy.clone()));
        *guard = Some((proxy, agent.clone()));
        agent
    }
}

pub(crate) fn transport() -> &'static UreqTransport {
    static TRANSPORT: OnceLock<UreqTransport> = OnceLock::new();
    TRANSPORT.get_or_init(|| UreqTransport::new(RootCerts::PlatformVerifier, true))
}

impl HttpTransport for UreqTransport {
    fn send_once(&self, req: &HttpWireRequest<'_>) -> Result<HttpWireResponse, HttpWireFailure> {
        #[cfg(target_os = "android")]
        if self.uses_platform_verifier && !crate::android_tls::is_ready() {
            return Err(HttpWireFailure::BeforeSend {
                kind: HttpError::Unsupported,
                detail: None,
            });
        }
        if req.io_timeout.is_zero() {
            return Err(HttpWireFailure::BeforeSend {
                kind: HttpError::Timeout,
                detail: None,
            });
        }
        let agent = self.agent_for(req.url);
        let outbound = build_outbound_request(req)?;
        let connect_timeout = req.connect_timeout.min(req.io_timeout);
        let outbound = agent
            .configure_request(outbound)
            .timeout_global(Some(req.io_timeout))
            .timeout_connect(Some(connect_timeout))
            .timeout_per_read(Some(req.io_timeout))
            .timeout_per_write(Some(req.io_timeout))
            .build();
        let deadline = Instant::now().checked_add(req.io_timeout);
        let response = agent.run(outbound).map_err(library_failure)?;
        let status = response.status().as_u16();
        let headers = raw_headers(response.headers());
        let reader = response
            .into_body()
            .into_with_config()
            .limit(req.max_response_bytes)
            .reader();
        Ok(HttpWireResponse {
            status,
            headers,
            body: Box::new(UreqWireBody {
                reader,
                deadline,
                eof: false,
            }),
        })
    }
}

struct UreqWireBody {
    reader: ureq::BodyReader<'static>,
    deadline: Option<Instant>,
    eof: bool,
}

impl HttpWireBody for UreqWireBody {
    fn read(&mut self, buf: &mut [u8]) -> Result<usize, HttpWireFailure> {
        if self.eof || buf.is_empty() {
            return Ok(0);
        }
        if self
            .deadline
            .is_some_and(|deadline| Instant::now() >= deadline)
        {
            return Err(HttpWireFailure::AfterSend {
                kind: HttpError::Timeout,
                detail: None,
            });
        }
        match self.reader.read(buf) {
            Ok(0) => {
                self.eof = true;
                Ok(0)
            }
            Ok(count) => Ok(count),
            Err(error) => Err(after_send_failure(error.into())),
        }
    }
}

fn build_outbound_request<'a>(
    req: &HttpWireRequest<'a>,
) -> Result<ureq::http::Request<&'a [u8]>, HttpWireFailure> {
    let method = match req.method {
        HttpMethod::Get => "GET",
        HttpMethod::Post => "POST",
        HttpMethod::Put => "PUT",
        HttpMethod::Propfind => "PROPFIND",
    };
    let mut builder = ureq::http::Request::builder().method(method).uri(req.url);
    for (name, value) in req.headers {
        builder = builder.header(name.as_str(), value.as_str());
    }
    builder
        .body(req.body)
        .map_err(|_| HttpWireFailure::BeforeSend {
            kind: HttpError::InvalidUrl,
            detail: None,
        })
}

fn raw_headers(headers: &ureq::http::HeaderMap) -> Vec<RawHeader> {
    headers
        .iter()
        .map(|(name, value)| {
            (
                name.as_str().to_owned(),
                Zeroizing::new(value.as_bytes().to_vec()),
            )
        })
        .collect()
}

fn rustls_io_failure(err: &std::io::Error) -> Option<HttpWireFailure> {
    let tls = err
        .get_ref()
        .and_then(|inner| inner.downcast_ref::<rustls::Error>())?;
    let detail = Some(SystemErrorDetail::new(SystemErrorDomain::Tls, 1));
    let before_send = matches!(
        tls,
        rustls::Error::InvalidCertificate(_) | rustls::Error::NoCertificatesPresented
    );
    Some(if before_send {
        HttpWireFailure::BeforeSend {
            kind: HttpError::Tls,
            detail,
        }
    } else {
        HttpWireFailure::AfterSend {
            kind: HttpError::Tls,
            detail,
        }
    })
}

fn library_failure(error: ureq::Error) -> HttpWireFailure {
    let tls_detail = Some(SystemErrorDetail::new(SystemErrorDomain::Tls, 1));
    // Only connector/configuration failures with proven zero HTTP bytes sent
    // return BeforeSend. All uncertain I/O and post-send errors return AfterSend.
    match error {
        ureq::Error::Tls(_) | ureq::Error::Rustls(_) | ureq::Error::TlsRequired => {
            HttpWireFailure::BeforeSend {
                kind: HttpError::Tls,
                detail: tls_detail,
            }
        }
        ureq::Error::Io(ref err) => {
            if let Some(failure) = rustls_io_failure(err) {
                return failure;
            }
            if matches!(
                err.kind(),
                std::io::ErrorKind::TimedOut | std::io::ErrorKind::WouldBlock
            ) {
                HttpWireFailure::AfterSend {
                    kind: HttpError::Timeout,
                    detail: None,
                }
            } else {
                HttpWireFailure::AfterSend {
                    kind: HttpError::Network,
                    detail: None,
                }
            }
        }
        ureq::Error::Timeout(ureq::Timeout::Connect | ureq::Timeout::Resolve) => {
            HttpWireFailure::BeforeSend {
                kind: HttpError::Timeout,
                detail: None,
            }
        }
        ureq::Error::Timeout(_) => HttpWireFailure::AfterSend {
            kind: HttpError::Timeout,
            detail: None,
        },
        ureq::Error::BodyExceedsLimit(_) | ureq::Error::LargeResponseHeader(_, _) => {
            HttpWireFailure::AfterSend {
                kind: HttpError::TooLarge,
                detail: None,
            }
        }
        ureq::Error::RequireHttpsOnly(_) => HttpWireFailure::BeforeSend {
            kind: HttpError::PlaintextDisallowed,
            detail: None,
        },
        ureq::Error::HostNotFound
        | ureq::Error::InvalidProxyUrl
        | ureq::Error::ConnectProxyFailed(_)
        | ureq::Error::ConnectionFailed => HttpWireFailure::BeforeSend {
            kind: HttpError::Network,
            detail: None,
        },
        ureq::Error::BadUri(_) => HttpWireFailure::BeforeSend {
            kind: HttpError::InvalidUrl,
            detail: None,
        },
        _ => HttpWireFailure::AfterSend {
            kind: HttpError::Network,
            detail: None,
        },
    }
}

fn after_send_failure(error: ureq::Error) -> HttpWireFailure {
    match library_failure(error) {
        HttpWireFailure::BeforeSend { kind, detail }
        | HttpWireFailure::AfterSend { kind, detail } => {
            HttpWireFailure::AfterSend { kind, detail }
        }
    }
}

fn build_agent(roots: RootCerts, proxy: Option<ureq::Proxy>) -> ureq::Agent {
    let tls = TlsConfig::builder()
        .provider(TlsProvider::Rustls)
        .root_certs(roots)
        .unversioned_rustls_crypto_provider(ring_provider())
        .build();
    ureq::Agent::config_builder()
        .tls_config(tls)
        .proxy(proxy)
        .https_only(true)
        .max_redirects(0)
        .http_status_as_error(false)
        .allow_non_standard_methods(true)
        .max_response_header_size(MAX_RESPONSE_HEADER_BLOCK_BYTES)
        .build()
        .new_agent()
}

#[cfg(test)]
mod tests {
    use std::time::Duration;

    use super::tls_fixture::{Fixture, body_response};
    use super::*;

    fn roots(fixtures: &[&Fixture]) -> RootCerts {
        let certificates: Vec<_> = fixtures
            .iter()
            .map(|fixture| ureq::tls::Certificate::from_der(&fixture.root_der).to_owned())
            .collect();
        RootCerts::new_with_certs(&certificates)
    }

    fn read_body(body: &mut dyn HttpWireBody) -> Result<Zeroizing<Vec<u8>>, HttpWireFailure> {
        let mut out = Zeroizing::new(Vec::new());
        let mut buf = Zeroizing::new([0u8; 8192]);
        loop {
            let count = body.read(&mut *buf)?;
            if count == 0 {
                return Ok(out);
            }
            out.extend_from_slice(&buf[..count]);
        }
    }

    type CollectedResponse = (u16, Vec<RawHeader>, Zeroizing<Vec<u8>>);

    fn send_with<F>(
        transport: &UreqTransport,
        method: HttpMethod,
        url: &str,
        headers: &[(String, Zeroizing<String>)],
        body: &[u8],
        max_response_bytes: u64,
        configure: F,
    ) -> Result<CollectedResponse, HttpWireFailure>
    where
        F: FnOnce(&mut HttpWireRequest<'_>),
    {
        let mut req = HttpWireRequest {
            method,
            url,
            headers,
            body,
            connect_timeout: Duration::from_secs(1),
            io_timeout: Duration::from_secs(2),
            max_response_bytes,
        };
        configure(&mut req);
        let mut response = transport.send_once(&req)?;
        let bytes = read_body(response.body.as_mut())?;
        Ok((response.status, response.headers, bytes))
    }

    fn connect_proxy(
        target: std::net::SocketAddr,
    ) -> (
        ureq::Proxy,
        std::sync::mpsc::Receiver<bool>,
        std::thread::JoinHandle<()>,
    ) {
        use std::io::{Read, Write};
        use std::net::{Shutdown, TcpListener, TcpStream};
        let listener = TcpListener::bind((std::net::Ipv4Addr::LOCALHOST, 0)).unwrap();
        listener.set_nonblocking(true).unwrap();
        let proxy =
            ureq::Proxy::new(&format!("http://{}", listener.local_addr().unwrap())).unwrap();
        let (tx, rx) = std::sync::mpsc::channel();
        let worker = std::thread::spawn(move || {
            let deadline = Instant::now() + Duration::from_secs(3);
            let mut client = loop {
                match listener.accept() {
                    Ok((socket, _)) => break socket,
                    Err(e)
                        if e.kind() == std::io::ErrorKind::WouldBlock
                            && Instant::now() < deadline =>
                    {
                        std::thread::park_timeout(Duration::from_millis(5));
                    }
                    _ => {
                        let _ = tx.send(false);
                        return;
                    }
                }
            };
            client.set_nonblocking(false).unwrap();
            client
                .set_read_timeout(Some(Duration::from_secs(2)))
                .unwrap();
            client
                .set_write_timeout(Some(Duration::from_secs(2)))
                .unwrap();
            let mut header = Vec::new();
            let mut byte = [0u8; 1];
            while header.len() < 8192 && !header.ends_with(b"\r\n\r\n") {
                if client.read_exact(&mut byte).is_err() {
                    let _ = tx.send(false);
                    return;
                }
                header.push(byte[0]);
            }
            let expected = format!("CONNECT {target} HTTP/1.1\r\n");
            let valid = header.starts_with(expected.as_bytes());
            let _ = tx.send(valid);
            if !valid {
                return;
            }
            let mut upstream = TcpStream::connect_timeout(&target, Duration::from_secs(1)).unwrap();
            upstream
                .set_read_timeout(Some(Duration::from_secs(2)))
                .unwrap();
            upstream
                .set_write_timeout(Some(Duration::from_secs(2)))
                .unwrap();
            client
                .write_all(b"HTTP/1.1 200 Connection Established\r\n\r\n")
                .unwrap();
            let mut client_read = client.try_clone().unwrap();
            let mut upstream_write = upstream.try_clone().unwrap();
            let outgoing = std::thread::spawn(move || {
                let _ = std::io::copy(&mut client_read, &mut upstream_write);
                let _ = upstream_write.shutdown(Shutdown::Write);
            });
            let _ = std::io::copy(&mut upstream, &mut client);
            let _ = client.flush();
            let _ = client.shutdown(Shutdown::Write);
            let _ = upstream.shutdown(Shutdown::Both);
            outgoing.join().unwrap();
        });
        (proxy, rx, worker)
    }

    #[test]
    fn https_connect_proxy_preserves_end_to_end_certificate_validation() {
        let fixture =
            Fixture::new(|_, _| Some(body_response("200 OK", &[], b"synthetic-proxied-body")));
        let target = fixture
            .origin
            .strip_prefix("https://")
            .unwrap()
            .parse()
            .unwrap();
        let (proxy, observed, worker) = connect_proxy(target);
        let adapter = UreqTransport::with_roots_and_proxy(roots(&[&fixture]), Some(proxy));
        let result = send_with(
            &adapter,
            HttpMethod::Get,
            &fixture.origin,
            &[],
            b"",
            1024,
            |_| {},
        );
        assert!(observed.recv_timeout(Duration::from_secs(3)).unwrap());
        worker.join().unwrap();
        let (status, _, body) = result.expect("trusted TLS must work through the CONNECT tunnel");
        assert_eq!(status, 200);
        assert!(body.as_slice() == b"synthetic-proxied-body");
        assert_eq!(fixture.captured_len(), 1);

        let wrong_root = Fixture::new(|_, _| None);
        let (proxy, observed, worker) = connect_proxy(target);
        let untrusted = UreqTransport::with_roots_and_proxy(roots(&[&wrong_root]), Some(proxy));
        let result = send_with(
            &untrusted,
            HttpMethod::Get,
            &fixture.origin,
            &[],
            b"",
            1024,
            |_| {},
        );
        assert!(observed.recv_timeout(Duration::from_secs(3)).unwrap());
        worker.join().unwrap();
        assert!(matches!(
            result,
            Err(HttpWireFailure::BeforeSend {
                kind: HttpError::Tls,
                ..
            })
        ));
        assert_eq!(
            fixture.captured_len(),
            1,
            "untrusted TLS must not release an HTTP request"
        );
    }

    #[test]
    fn explicit_fixture_roots_always_select_direct_agent() {
        let fixture = Fixture::new(|_, _| Some(body_response("200 OK", &[], b"synthetic-direct")));
        let adapter = UreqTransport::with_roots(roots(&[&fixture]));
        assert!(adapter.resolve_proxy(&fixture.origin).is_none());
        let (status, _, body) = send_with(
            &adapter,
            HttpMethod::Get,
            &fixture.origin,
            &[],
            b"",
            1024,
            |_| {},
        )
        .unwrap();
        assert_eq!(status, 200);
        assert!(body.as_slice() == b"synthetic-direct");
        assert!(adapter.proxied.lock().unwrap().is_none());
    }

    #[test]
    fn trusted_loopback_https_streams_bytes_and_raw_headers() {
        let fixture = Fixture::new(|_, _| {
            let mut raw = b"HTTP/1.1 200 OK\r\nConnection: close\r\nETag: \"revision-1\"\r\nLocation: https://example.test/next\r\nContent-Encoding: identity\r\nX-Raw: synthetic-value\r\nX-NonUtf8: ".to_vec();
            raw.extend_from_slice(&[0xff, 0xfe, 0x80]);
            raw.extend_from_slice(b"\r\nContent-Length: 14\r\n\r\nsynthetic-body");
            Some(raw)
        });
        let transport = UreqTransport::with_roots(roots(&[&fixture]));
        let outbound_headers = vec![
            (
                "Authorization".to_owned(),
                Zeroizing::new("Bearer synthetic-token".to_owned()),
            ),
            (
                "Accept-Encoding".to_owned(),
                Zeroizing::new("identity".to_owned()),
            ),
        ];
        let (status, headers, body) = send_with(
            &transport,
            HttpMethod::Get,
            &fixture.origin,
            &outbound_headers,
            b"",
            1024,
            |_| {},
        )
        .expect("trusted HTTPS request must complete");
        assert_eq!(status, 200);
        assert_eq!(body.as_slice(), b"synthetic-body");
        assert!(
            headers
                .iter()
                .any(|(name, value)| name == "etag" && value.as_slice() == b"\"revision-1\"")
        );
        assert!(
            headers.iter().any(|(name, value)| name == "location"
                && value.as_slice() == b"https://example.test/next")
        );
        assert!(
            headers
                .iter()
                .any(|(name, value)| name == "content-encoding" && value.as_slice() == b"identity")
        );
        assert!(
            headers
                .iter()
                .any(|(name, value)| name == "content-length" && value.as_slice() == b"14")
        );
        assert!(
            headers
                .iter()
                .any(|(name, value)| name == "x-raw" && value.as_slice() == b"synthetic-value")
        );
        assert!(
            headers
                .iter()
                .any(|(name, value)| name == "x-nonutf8" && value.as_slice() == [0xff, 0xfe, 0x80]),
            "non-UTF8 header bytes must pass through raw for Core allowlist filtering"
        );
        assert_eq!(fixture.captured_len(), 1);
        let captured = fixture.captured_snapshot();
        assert!(
            captured[0]
                .windows(b"accept-encoding: identity".len())
                .any(|value| value.eq_ignore_ascii_case(b"accept-encoding: identity")),
            "outbound headers must reach the wire"
        );
        assert!(
            captured[0]
                .windows(b"authorization: bearer synthetic-token".len())
                .any(|value| value.eq_ignore_ascii_case(b"authorization: bearer synthetic-token"))
        );
    }

    #[test]
    fn ureq_transport_accepts_304_not_modified_with_content_length_and_empty_body() {
        let fixture = Fixture::new(|_, _| {
            Some(b"HTTP/1.1 304 Not Modified\r\nConnection: close\r\nETag: \"revision-1\"\r\nContent-Length: 4096\r\n\r\n".to_vec())
        });
        let transport = UreqTransport::with_roots(roots(&[&fixture]));
        let request = keeva_core::http::HttpRequest {
            method: HttpMethod::Get,
            url: Zeroizing::new(fixture.origin.clone()),
            headers: vec![keeva_core::http::HttpHeader {
                name: "If-None-Match".into(),
                value: Zeroizing::new("\"revision-1\"".into()),
            }],
            body: Zeroizing::new(Vec::new()),
            max_response_bytes: 4096,
            connect_timeout_ms: 1000,
            total_timeout_ms: 2000,
            mutating: false,
        };
        let clock = keeva_core::SystemClock::default();
        let (response, detail) = keeva_core::http::execute(request, &transport, &clock);
        let response = response.expect("real ureq 304 must not read representation bytes");
        assert_eq!(detail, None);
        assert_eq!(response.status, 304);
        assert!(response.body.is_empty());
        assert_eq!(fixture.captured_len(), 1);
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
            let adapter = UreqTransport::with_roots(certs);
            let failure = send_with(&adapter, HttpMethod::Get, url, &[], b"", 1024, |_| {})
                .expect_err("untrusted or mismatched SAN must fail");
            assert_eq!(
                failure,
                HttpWireFailure::BeforeSend {
                    kind: HttpError::Tls,
                    detail: Some(SystemErrorDetail::new(SystemErrorDomain::Tls, 1)),
                },
                "certificate rejection must be BeforeSend TLS failure"
            );
        }
        let prod_failure = send_with(
            transport(),
            HttpMethod::Get,
            &trusted.origin,
            &[],
            b"",
            1024,
            |_| {},
        )
        .expect_err("production transport must reject synthetic root");
        assert_eq!(
            prod_failure,
            HttpWireFailure::BeforeSend {
                kind: HttpError::Tls,
                detail: Some(SystemErrorDetail::new(SystemErrorDomain::Tls, 1)),
            }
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
            let adapter = UreqTransport::with_roots(roots(&[&fixture]));
            let failure = send_with(
                &adapter,
                HttpMethod::Get,
                &fixture.origin,
                &[],
                b"",
                8,
                |_| {},
            )
            .expect_err("overflowing body must fail during streaming read");
            assert_eq!(
                failure,
                HttpWireFailure::AfterSend {
                    kind: HttpError::TooLarge,
                    detail: None,
                },
                "streaming overflow must report AfterSend TooLarge"
            );
        }
        let exact = Fixture::new(|_, _| Some(body_response("200 OK", &[], b"12345678")));
        let adapter = UreqTransport::with_roots(roots(&[&exact]));
        let (status, _, body) = send_with(
            &adapter,
            HttpMethod::Get,
            &exact.origin,
            &[],
            b"",
            8,
            |_| {},
        )
        .expect("exact byte budget must succeed");
        assert_eq!(status, 200);
        assert_eq!(body.as_slice(), b"12345678");
    }

    #[test]
    fn content_length_and_chunked_bodies_stream_without_eager_read() {
        let sized = Fixture::new(|_, _| Some(body_response("200 OK", &[], b"hello world")));
        let adapter = UreqTransport::with_roots(roots(&[&sized]));
        let (_, _, body) = send_with(
            &adapter,
            HttpMethod::Get,
            &sized.origin,
            &[],
            b"",
            1024,
            |_| {},
        )
        .expect("sized body");
        assert_eq!(body.as_slice(), b"hello world");

        let chunked = Fixture::new(|_, _| {
            Some(b"HTTP/1.1 200 OK\r\nConnection: close\r\nTransfer-Encoding: chunked\r\n\r\n5\r\nhello\r\n6\r\n world\r\n0\r\n\r\n".to_vec())
        });
        let adapter = UreqTransport::with_roots(roots(&[&chunked]));
        let (_, _, body) = send_with(
            &adapter,
            HttpMethod::Get,
            &chunked.origin,
            &[],
            b"",
            1024,
            |_| {},
        )
        .expect("chunked body");
        assert_eq!(body.as_slice(), b"hello world");
    }

    #[test]
    fn redirects_are_disabled_and_dropping_3xx_body_does_not_stall() {
        let target = Fixture::new(|_, _| panic!("adapter must not automatically follow redirects"));
        for method in [
            HttpMethod::Get,
            HttpMethod::Post,
            HttpMethod::Put,
            HttpMethod::Propfind,
        ] {
            let destination = target.origin.clone();
            let source = Fixture::new(move |_, _| {
                Some(format!(
                    "HTTP/1.1 302 Found\r\nLocation: {destination}/next\r\nTransfer-Encoding: chunked\r\nConnection: close\r\n\r\n"
                ).into_bytes())
            });
            let adapter = UreqTransport::with_roots(roots(&[&source, &target]));
            let req = HttpWireRequest {
                method,
                url: &source.origin,
                headers: &[],
                body: b"synthetic-body",
                connect_timeout: Duration::from_secs(1),
                io_timeout: Duration::from_secs(2),
                max_response_bytes: 1024,
            };
            let started = Instant::now();
            let response = adapter
                .send_once(&req)
                .expect("send_once must return 3xx metadata without reading body");
            assert_eq!(response.status, 302);
            assert!(
                response
                    .headers
                    .iter()
                    .any(|(name, value)| name == "location"
                        && value.as_slice() == format!("{}/next", target.origin).as_bytes())
            );
            drop(response);
            assert!(started.elapsed() < Duration::from_secs(1));
            assert_eq!(source.captured_len(), 1);
        }
        assert_eq!(target.captured_len(), 0);
    }

    #[test]
    fn io_timeout_disconnect_and_propfind_work_across_wire_seam() {
        let slow = Fixture::new(|_, _| {
            std::thread::sleep(Duration::from_millis(120));
            Some(body_response("200 OK", &[], b"late"))
        });
        let adapter = UreqTransport::with_roots(roots(&[&slow]));
        let started = Instant::now();
        let failure = send_with(
            &adapter,
            HttpMethod::Get,
            &slow.origin,
            &[],
            b"",
            1024,
            |req| req.io_timeout = Duration::from_millis(40),
        )
        .expect_err("slow response must time out");
        assert_eq!(
            failure,
            HttpWireFailure::AfterSend {
                kind: HttpError::Timeout,
                detail: None,
            }
        );
        assert!(started.elapsed() < Duration::from_secs(1));

        let disconnected = Fixture::new(|_, _| None);
        let adapter = UreqTransport::with_roots(roots(&[&disconnected]));
        let failure = send_with(
            &adapter,
            HttpMethod::Put,
            &disconnected.origin,
            &[],
            b"synthetic-ciphertext",
            1024,
            |_| {},
        )
        .expect_err("disconnect must fail");
        assert_eq!(
            failure,
            HttpWireFailure::AfterSend {
                kind: HttpError::Network,
                detail: None,
            }
        );
        assert_eq!(disconnected.captured_len(), 1);

        let propfind =
            Fixture::new(|_, _| Some(body_response("207 Multi-Status", &[], b"<d:multistatus/>")));
        let adapter = UreqTransport::with_roots(roots(&[&propfind]));
        let (status, _, body) = send_with(
            &adapter,
            HttpMethod::Propfind,
            &propfind.origin,
            &[("Depth".to_owned(), Zeroizing::new("1".to_owned()))],
            b"<propfind/>",
            1024,
            |_| {},
        )
        .expect("PROPFIND must be forwarded");
        assert_eq!(status, 207);
        assert_eq!(body.as_slice(), b"<d:multistatus/>");
    }

    #[test]
    fn raw_headers_are_bounded_at_64kib_and_non_identity_encoding_or_error_statuses_pass_through() {
        let fixture = Fixture::new(|_, _| {
            let mut reply =
                b"HTTP/1.1 200 OK\r\nConnection: close\r\nContent-Length: 0\r\n".to_vec();
            for _ in 0..10 {
                reply.extend_from_slice(b"X-Large-Block: ");
                reply.extend_from_slice(&vec![b'x'; 8000]);
                reply.extend_from_slice(b"\r\n");
            }
            reply.extend_from_slice(b"\r\n");
            Some(reply)
        });
        let adapter = UreqTransport::with_roots(roots(&[&fixture]));
        let failure = send_with(
            &adapter,
            HttpMethod::Get,
            &fixture.origin,
            &[],
            b"",
            1024,
            |_| {},
        )
        .expect_err("header block exceeding 64 KiB must be rejected");
        assert_eq!(
            failure,
            HttpWireFailure::AfterSend {
                kind: HttpError::TooLarge,
                detail: None,
            }
        );

        let encoded = Fixture::new(|_, _| {
            Some(body_response(
                "200 OK",
                &[("Content-Encoding", "gzip")],
                b"raw-bytes-for-core",
            ))
        });
        let adapter = UreqTransport::with_roots(roots(&[&encoded]));
        let (status, headers, body) = send_with(
            &adapter,
            HttpMethod::Get,
            &encoded.origin,
            &[],
            b"",
            1024,
            |_| {},
        )
        .expect("adapter must return raw encoding header and raw bytes for Core policy");
        assert_eq!(status, 200);
        assert!(
            headers
                .iter()
                .any(|(name, value)| name == "content-encoding" && value.as_slice() == b"gzip")
        );
        assert_eq!(body.as_slice(), b"raw-bytes-for-core");

        for status_line in [
            "401 Unauthorized",
            "412 Precondition Failed",
            "500 Server Error",
        ] {
            let fixture = Fixture::new(move |_, _| {
                Some(body_response(status_line, &[], b"synthetic-status-body"))
            });
            let adapter = UreqTransport::with_roots(roots(&[&fixture]));
            let (status, _, body) = send_with(
                &adapter,
                HttpMethod::Get,
                &fixture.origin,
                &[],
                b"",
                1024,
                |_| {},
            )
            .expect("HTTP error status must return raw response");
            assert!(status >= 400);
            assert_eq!(body.as_slice(), b"synthetic-status-body");
        }
    }

    #[test]
    fn transport_dependency_logging_is_disabled_at_compile_time() {
        assert_eq!(log::STATIC_MAX_LEVEL, log::LevelFilter::Off);
    }

    #[test]
    fn failure_phases_preserve_proven_pre_send_versus_after_send_evidence() {
        let wrong_name = Fixture::with_san("wrong.example.test", |_, _| {
            panic!("TLS handshake failure must not send HTTP")
        });
        let adapter = UreqTransport::with_roots(roots(&[&wrong_name]));
        assert_eq!(
            send_with(
                &adapter,
                HttpMethod::Put,
                &wrong_name.origin,
                &[],
                b"synthetic",
                1024,
                |_| {},
            )
            .err(),
            Some(HttpWireFailure::BeforeSend {
                kind: HttpError::Tls,
                detail: Some(SystemErrorDetail::new(SystemErrorDomain::Tls, 1)),
            })
        );
        assert_eq!(wrong_name.captured_len(), 0);

        assert_eq!(
            library_failure(ureq::Error::HostNotFound),
            HttpWireFailure::BeforeSend {
                kind: HttpError::Network,
                detail: None,
            }
        );
        assert_eq!(
            library_failure(ureq::Error::Timeout(ureq::Timeout::Connect)),
            HttpWireFailure::BeforeSend {
                kind: HttpError::Timeout,
                detail: None,
            }
        );
        assert_eq!(
            library_failure(ureq::Error::Timeout(ureq::Timeout::Resolve)),
            HttpWireFailure::BeforeSend {
                kind: HttpError::Timeout,
                detail: None,
            }
        );
        assert_eq!(
            library_failure(ureq::Error::Timeout(ureq::Timeout::Global)),
            HttpWireFailure::AfterSend {
                kind: HttpError::Timeout,
                detail: None,
            }
        );
        assert_eq!(
            library_failure(ureq::Error::Io(std::io::Error::new(
                std::io::ErrorKind::ConnectionRefused,
                "synthetic-io"
            ))),
            HttpWireFailure::AfterSend {
                kind: HttpError::Network,
                detail: None,
            }
        );

        let truncated = Fixture::new(|_, _| {
            Some(
                b"HTTP/1.1 200 OK\r\nContent-Length: 10\r\nConnection: close\r\n\r\nshort".to_vec(),
            )
        });
        let adapter = UreqTransport::with_roots(roots(&[&truncated]));
        assert_eq!(
            send_with(
                &adapter,
                HttpMethod::Put,
                &truncated.origin,
                &[],
                b"synthetic",
                1024,
                |_| {},
            )
            .err(),
            Some(HttpWireFailure::AfterSend {
                kind: HttpError::Network,
                detail: None,
            })
        );
        assert_eq!(truncated.captured_len(), 1);
    }

    #[test]
    fn plaintext_http_is_rejected_before_send_by_agent_https_only() {
        for url in ["http://127.0.0.1/private", "http://192.168.1.1/private"] {
            let failure = send_with(transport(), HttpMethod::Get, url, &[], b"", 1024, |_| {})
                .expect_err("https_only agent must reject plaintext HTTP");
            assert_eq!(
                failure,
                HttpWireFailure::BeforeSend {
                    kind: HttpError::PlaintextDisallowed,
                    detail: None,
                }
            );
        }
    }

    #[test]
    fn zero_budget_and_zero_timeout_are_enforced() {
        let unused = Fixture::new(|_, _| panic!("pre-send rejection must not open HTTP"));
        let adapter = UreqTransport::with_roots(roots(&[&unused]));

        assert_eq!(
            send_with(
                &adapter,
                HttpMethod::Get,
                &unused.origin,
                &[],
                b"",
                1024,
                |req| req.io_timeout = Duration::ZERO,
            )
            .err(),
            Some(HttpWireFailure::BeforeSend {
                kind: HttpError::Timeout,
                detail: None,
            })
        );
        assert_eq!(unused.captured_len(), 0);

        let empty_ok = Fixture::new(|_, _| Some(body_response("200 OK", &[], b"")));
        let adapter = UreqTransport::with_roots(roots(&[&empty_ok]));
        let (status, _, body) = send_with(
            &adapter,
            HttpMethod::Get,
            &empty_ok.origin,
            &[],
            b"",
            0,
            |_| {},
        )
        .expect("zero-byte budget must accept empty response");
        assert_eq!(status, 200);
        assert!(body.is_empty());

        let one_byte = Fixture::new(|_, _| Some(body_response("200 OK", &[], b"x")));
        let adapter = UreqTransport::with_roots(roots(&[&one_byte]));
        assert_eq!(
            send_with(
                &adapter,
                HttpMethod::Get,
                &one_byte.origin,
                &[],
                b"",
                0,
                |_| {}
            )
            .err(),
            Some(HttpWireFailure::AfterSend {
                kind: HttpError::TooLarge,
                detail: None,
            })
        );
    }

    #[test]
    fn thirty_three_outbound_wire_headers_reach_the_wire_without_adapter_count_cap() {
        let fixture = Fixture::new(|_, _| Some(body_response("200 OK", &[], b"ok")));
        let adapter = UreqTransport::with_roots(roots(&[&fixture]));
        let mut headers: Vec<_> = (0..32)
            .map(|i| (format!("X-Caller-{i}"), Zeroizing::new("v".to_owned())))
            .collect();
        headers.push((
            "Accept-Encoding".to_owned(),
            Zeroizing::new("identity".to_owned()),
        ));
        let (status, _, body) = send_with(
            &adapter,
            HttpMethod::Get,
            &fixture.origin,
            &headers,
            b"",
            1024,
            |_| {},
        )
        .expect("32 caller headers plus Accept-Encoding (33 wire headers) must be sent");
        assert_eq!(status, 200);
        assert_eq!(body.as_slice(), b"ok");
        assert_eq!(fixture.captured_len(), 1);
    }

    #[test]
    fn raw_headers_allow_over_64_headers_and_over_8k_unlisted_fields_within_64kib_cap() {
        let many_headers = Fixture::new(|_, _| {
            let mut reply =
                b"HTTP/1.1 200 OK\r\nConnection: close\r\nContent-Length: 0\r\nETag: \"v1\"\r\n"
                    .to_vec();
            for i in 0..80 {
                reply.extend_from_slice(format!("X-Pad-{i}: v\r\n").as_bytes());
            }
            reply.extend_from_slice(b"\r\n");
            Some(reply)
        });
        let adapter = UreqTransport::with_roots(roots(&[&many_headers]));
        let (status, headers, _) = send_with(
            &adapter,
            HttpMethod::Get,
            &many_headers.origin,
            &[],
            b"",
            1024,
            |_| {},
        )
        .expect("responses with >64 headers inside 64 KiB block must pass through raw");
        assert_eq!(status, 200);
        assert!(headers.len() >= 83);
        assert!(
            headers
                .iter()
                .any(|(name, value)| name == "etag" && value.as_slice() == b"\"v1\"")
        );

        let large_unlisted = Fixture::new(|_, _| {
            let mut reply =
                b"HTTP/1.1 200 OK\r\nConnection: close\r\nContent-Length: 0\r\nX-Large-Unlisted: "
                    .to_vec();
            reply.extend_from_slice(&vec![b'u'; 9 * 1024]);
            reply.extend_from_slice(b"\r\n\r\n");
            Some(reply)
        });
        let adapter = UreqTransport::with_roots(roots(&[&large_unlisted]));
        let (status, headers, _) = send_with(
            &adapter,
            HttpMethod::Get,
            &large_unlisted.origin,
            &[],
            b"",
            1024,
            |_| {},
        )
        .expect("unlisted >8 KiB header inside 64 KiB block must pass through raw");
        assert_eq!(status, 200);
        assert!(
            headers
                .iter()
                .any(|(name, value)| name == "x-large-unlisted" && value.len() == 9 * 1024)
        );
    }

    #[test]
    fn ureq_http_error_maps_to_after_send_network_while_bad_outbound_is_before_send() {
        let http_err = ureq::http::Response::builder()
            .status(1000)
            .body(())
            .expect_err("invalid status produces http::Error");
        assert_eq!(
            library_failure(ureq::Error::Http(http_err)),
            HttpWireFailure::AfterSend {
                kind: HttpError::Network,
                detail: None,
            }
        );

        let unused = Fixture::new(|_, _| panic!("malformed outbound request must not send"));
        let adapter = UreqTransport::with_roots(roots(&[&unused]));
        assert_eq!(
            send_with(
                &adapter,
                HttpMethod::Get,
                &unused.origin,
                &[("Bad Header".to_owned(), Zeroizing::new("v".to_owned()))],
                b"",
                1024,
                |_| {},
            )
            .err(),
            Some(HttpWireFailure::BeforeSend {
                kind: HttpError::InvalidUrl,
                detail: None,
            })
        );
        assert_eq!(unused.captured_len(), 0);
    }

    #[test]
    fn eleven_mib_response_streams_beyond_ureq_10mib_default_within_budget() {
        const ELEVEN_MIB: usize = 11 * 1024 * 1024;
        let fixture = Fixture::new(|_, _| {
            let payload = Zeroizing::new(vec![0x5a; ELEVEN_MIB]);
            Some(body_response("200 OK", &[], &payload))
        });
        let adapter = UreqTransport::with_roots(roots(&[&fixture]));
        let (status, _, body) = send_with(
            &adapter,
            HttpMethod::Get,
            &fixture.origin,
            &[],
            b"",
            ELEVEN_MIB as u64,
            |req| req.io_timeout = Duration::from_secs(5),
        )
        .expect("11 MiB response within max_response_bytes must stream past ureq 10 MiB default");
        assert_eq!(status, 200);
        assert_eq!(body.len(), ELEVEN_MIB);
        assert!(body.iter().all(|byte| *byte == 0x5a));
    }
}
// Test-only helper for crates/keeva_facade/src/http.rs.
// Generated keys and request/response bytes must never be logged.
#[cfg(test)]
mod tls_fixture {
    use std::io::{self, Read, Write};
    use std::net::{Shutdown, TcpListener, TcpStream};
    use std::sync::atomic::{AtomicBool, Ordering};
    use std::sync::{Arc, Mutex, MutexGuard, mpsc};
    use std::thread::{self, JoinHandle};
    use std::time::{Duration, Instant};

    use keeva_core::Zeroizing;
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
