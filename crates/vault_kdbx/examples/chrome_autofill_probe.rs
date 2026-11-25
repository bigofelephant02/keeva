//! Internal Chrome Native Messaging relay and synthetic Keelune Core host.
#[cfg(not(target_os = "macos"))]
fn main() -> Result<(), &'static str> {
    Err("the Chrome autofill probe is implemented for macOS")
}

#[cfg(target_os = "macos")]
mod macos {
    use keepass::{Database, DatabaseKey, config::KdfConfig, db::fields};
    use serde::{Deserialize, Serialize};
    use std::{
        io::{self, BufRead, Read, Write},
        os::unix::net::{UnixListener, UnixStream},
        path::Path,
        sync::{Arc, Mutex},
        time::{Duration, Instant},
    };
    use vault_application::{
        CoreHost, SessionToken,
        autofill::{Autofill, LoginForm, LoginTarget},
    };
    use vault_domain::CoreError;
    use vault_kdbx::KdbxCodec;
    use zeroize::Zeroizing;

    const FRAME_LIMIT: usize = 256 * 1024;
    const TIMEOUT: Duration = Duration::from_secs(40);

    #[derive(Deserialize)]
    #[serde(rename_all = "camelCase", tag = "action", deny_unknown_fields)]
    enum Request {
        Status,
        Prepare {
            origin: String,
            document: String,
            revision: u64,
            witness: String,
            #[serde(default)]
            forms: Vec<LoginForm>,
        },
        Consume {
            request: u64,
            choice: usize,
            origin: String,
            document: String,
            revision: u64,
            witness: String,
            #[serde(default)]
            forms: Vec<LoginForm>,
        },
        Finish {
            request: u64,
            applied: bool,
        },
    }

    #[derive(Serialize)]
    struct Choice {
        #[serde(rename = "savedHost", skip_serializing_if = "Option::is_none")]
        saved_host: Option<String>,
        title: Option<String>,
        username: Option<String>,
    }

    #[derive(Serialize)]
    #[serde(rename_all = "camelCase", tag = "status")]
    enum Response<'a> {
        Ready,
        Offer {
            request: u64,
            candidates: Vec<Choice>,
        },
        Credential {
            login: LoginTarget,
            username: &'a str,
            password: &'a str,
        },
        Filled,
        TargetChanged,
        Denied {
            reason: &'a str,
        },
    }

    // The bridge accepts a bounded frame and writes it directly to the next
    // transport. No credential values go to diagnostics.
    fn read_frame(reader: &mut impl Read) -> io::Result<Zeroizing<Vec<u8>>> {
        let mut size = [0; 4];
        reader.read_exact(&mut size)?;
        let size = u32::from_ne_bytes(size) as usize;
        if size == 0 || size > FRAME_LIMIT {
            return Err(io::ErrorKind::InvalidData.into());
        }
        let mut frame = Zeroizing::new(vec![0; size]);
        reader.read_exact(&mut frame)?;
        Ok(frame)
    }

    fn write_frame(writer: &mut impl Write, frame: &[u8]) -> io::Result<()> {
        if frame.len() > FRAME_LIMIT {
            return Err(io::ErrorKind::InvalidData.into());
        }
        writer.write_all(&(frame.len() as u32).to_ne_bytes())?;
        writer.write_all(frame)?;
        writer.flush()
    }

    fn frame(response: Response<'_>) -> io::Result<Zeroizing<Vec<u8>>> {
        serde_json::to_vec(&response)
            .map(Zeroizing::new)
            .map_err(io::Error::other)
    }

    fn denied(error: CoreError) -> io::Result<Zeroizing<Vec<u8>>> {
        let reason = match error {
            CoreError::Locked | CoreError::StaleEpoch | CoreError::InvalidHandle => "revoked",
            CoreError::NotFound => "noRequest",
            CoreError::Conflict => "changed",
            CoreError::UnsupportedFormat => "targetUnavailable",
            _ => "rejected",
        };
        frame(Response::Denied { reason })
    }

    struct Session {
        host: CoreHost,
        token: SessionToken,
        consumptions: usize,
        deliveries: usize,
    }

    fn write_fixture(
        origin: &str,
        single: bool,
        output: &mut impl Write,
    ) -> Result<(), Box<dyn std::error::Error>> {
        let mut database = Database::new();
        database.config.kdf_config = KdfConfig::Aes { rounds: 10 };
        for (title, username, address) in [
            (
                "Synthetic first",
                "synthetic-first",
                format!("{origin}/login"),
            ),
            (
                "Synthetic second",
                "synthetic-second",
                format!("{origin}/login"),
            ),
            (
                "Synthetic other origin",
                "synthetic-other",
                "https://other.invalid/login".into(),
            ),
        ] {
            if single && username == "synthetic-second" {
                continue;
            }
            let mut root = database.root_mut();
            let mut entry = root.add_entry();
            entry.set_unprotected(fields::TITLE, title);
            entry.set_unprotected(fields::USERNAME, username);
            entry.set_unprotected(fields::URL, address);
            entry.set_protected(fields::PASSWORD, format!("{username}-fixture-password"));
        }
        database.save(output, DatabaseKey::new().with_password("synthetic-only"))?;
        Ok(())
    }

    #[test]
    fn same_site_offer_orders_exact_origin_and_respects_entry_restrictions() {
        let mut database = Database::new();
        database.config.kdf_config = KdfConfig::Aes { rounds: 10 };
        for (name, address, mode) in [
            ("A sibling", "https://a.xjjj.com", None),
            ("B exact", "https://b.xjjj.com", Some("仅此来源")),
            ("C restricted", "https://c.xjjj.com", Some("仅此来源")),
            ("D unknown", "https://d.xjjj.com", Some("unknown")),
            ("E explicit default", "https://e.xjjj.com", Some("同一网站")),
            ("F padded mode", "https://f.xjjj.com", Some(" 同一网站 ")),
        ] {
            let mut root = database.root_mut();
            let mut entry = root.add_entry();
            entry.set_unprotected(fields::TITLE, name);
            entry.set_unprotected(fields::USERNAME, name);
            entry.set_unprotected(fields::URL, address);
            entry.set_protected(fields::PASSWORD, format!("{name}-fixture"));
            if let Some(mode) = mode {
                entry.set_unprotected("Keelune Autofill", mode);
            }
        }
        let mut encrypted = Vec::new();
        database
            .save(
                &mut encrypted,
                DatabaseKey::new().with_password("synthetic-only"),
            )
            .unwrap();
        let host = CoreHost::default();
        let token = host
            .unlock(&KdbxCodec, &encrypted, "synthetic-only")
            .unwrap();
        let forms = serde_json::from_value::<Vec<LoginForm>>(serde_json::json!([{
            "actionOrigin": "https://b.xjjj.com",
            "hasActionOverride": false,
            "identifiers": [{"name": "user", "autocomplete": "username", "empty": true}],
            "passwords": [{"name": "password", "autocomplete": "current-password", "empty": true}]
        }]))
        .unwrap();
        let now = Instant::now();
        for expected in ["B exact", "A sibling"] {
            let mut flow = Autofill::default();
            let mut selection = None;
            let mut target = || {
                flow.observe_target(
                    "https://b.xjjj.com",
                    "synthetic".into(),
                    0,
                    "witness".into(),
                    &forms,
                )
                .unwrap()
            };
            let initial = target();
            let selected = target();
            flow.prepare(&host, token, initial, now, |offer| {
                assert_eq!(offer.candidates.len(), 3);
                assert_eq!(offer.candidates[0].title.as_deref(), Some("B exact"));
                assert_eq!(offer.candidates[0].saved_host, None);
                for (title, saved_host) in [
                    ("A sibling", "a.xjjj.com"),
                    ("E explicit default", "e.xjjj.com"),
                ] {
                    assert!(offer.candidates[1..].iter().any(|candidate| {
                        candidate.title.as_deref() == Some(title)
                            && candidate.saved_host.as_deref() == Some(saved_host)
                    }));
                }
                let choice = offer
                    .candidates
                    .iter()
                    .position(|candidate| candidate.title.as_deref() == Some(expected))
                    .unwrap();
                selection = Some((offer.request, choice));
                Ok(())
            })
            .unwrap();
            let (request, choice) = selection.unwrap();
            flow.consume(
                &host,
                token,
                request,
                choice,
                &selected,
                now,
                |credential| {
                    assert!(credential.username.as_str() == expected);
                    assert!(credential.password.as_str() == format!("{expected}-fixture"));
                    Ok(())
                },
            )
            .unwrap();
        }
    }

    impl Session {
        fn new(origin: &str) -> Result<Self, Box<dyn std::error::Error>> {
            let host = CoreHost::default();
            let token = Self::unlock(&host, origin, false)?;
            Ok(Self {
                host,
                token,
                consumptions: 0,
                deliveries: 0,
            })
        }

        fn unlock(
            host: &CoreHost,
            origin: &str,
            single: bool,
        ) -> Result<vault_application::SessionToken, Box<dyn std::error::Error>> {
            let mut encrypted = Vec::new();
            write_fixture(origin, single, &mut encrypted)?;
            Ok(host.unlock(&KdbxCodec, &encrypted, "synthetic-only")?)
        }

        fn respond(
            &mut self,
            flow: &mut Autofill,
            request: Request,
        ) -> io::Result<Zeroizing<Vec<u8>>> {
            match request {
                Request::Status => match self.host.session_revision(self.token) {
                    Ok(_) => frame(Response::Ready),
                    Err(error) => denied(error),
                },
                Request::Prepare {
                    origin,
                    document,
                    revision,
                    witness,
                    forms,
                } => {
                    let mut response = None;
                    let result = flow
                        .observe_target(&origin, document, revision, witness, &forms)
                        .and_then(|target| {
                            flow.prepare(&self.host, self.token, target, Instant::now(), |offer| {
                                response = Some(
                                    frame(Response::Offer {
                                        request: offer.request,
                                        candidates: offer
                                            .candidates
                                            .into_iter()
                                            .map(|candidate| Choice {
                                                title: candidate.title,
                                                username: candidate.username,
                                                saved_host: candidate.saved_host,
                                            })
                                            .collect(),
                                    })
                                    .map_err(|_| CoreError::Internal)?,
                                );
                                Ok(())
                            })
                        });
                    match result {
                        Ok(()) => response.ok_or(io::ErrorKind::InvalidData.into()),
                        Err(error) => denied(error),
                    }
                }
                Request::Consume {
                    request,
                    choice,
                    origin,
                    document,
                    revision,
                    witness,
                    forms,
                } => {
                    self.consumptions += 1;
                    let mut response = None;
                    let result = flow
                        .observe_target(&origin, document, revision, witness, &forms)
                        .and_then(|target| {
                            flow.consume(
                                &self.host,
                                self.token,
                                request,
                                choice,
                                &target,
                                Instant::now(),
                                |credential| {
                                    response = Some(
                                        frame(Response::Credential {
                                            login: target.login(),
                                            username: &credential.username,
                                            password: &credential.password,
                                        })
                                        .map_err(|_| CoreError::Internal)?,
                                    );
                                    Ok(())
                                },
                            )
                        });
                    match result {
                        Ok(()) => {
                            self.deliveries += 1;
                            response.ok_or(io::ErrorKind::InvalidData.into())
                        }
                        Err(error) => denied(error),
                    }
                }
                Request::Finish { request, applied } => {
                    let mut response = None;
                    match flow.finish(&self.host, self.token, request, applied, |applied| {
                        response = Some(
                            frame(if applied {
                                Response::Filled
                            } else {
                                Response::TargetChanged
                            })
                            .map_err(|_| CoreError::Internal)?,
                        );
                        Ok(())
                    }) {
                        Ok(()) => response.ok_or(io::ErrorKind::InvalidData.into()),
                        Err(error) => denied(error),
                    }
                }
            }
        }
    }

    fn serve(mut stream: UnixStream, session: &Mutex<Session>) -> io::Result<()> {
        stream.set_read_timeout(Some(TIMEOUT))?;
        stream.set_write_timeout(Some(Duration::from_secs(1)))?;
        let mut flow = Autofill::default();
        loop {
            let message = match read_frame(&mut stream) {
                Ok(message) => message,
                Err(error) if error.kind() == io::ErrorKind::UnexpectedEof => return Ok(()),
                Err(error) => return Err(error),
            };
            let request =
                serde_json::from_slice(&message).map_err(|_| io::ErrorKind::InvalidData)?;
            // Serialize the probe's final response and explicit lock command.
            let mut session = session.lock().map_err(|_| io::ErrorKind::Other)?;
            let response = session.respond(&mut flow, request)?;
            write_frame(&mut stream, &response)?;
        }
    }

    fn run_core(socket: &Path, origin: &str) -> Result<(), Box<dyn std::error::Error>> {
        let session = Arc::new(Mutex::new(Session::new(origin)?));
        let listener = UnixListener::bind(socket)?;
        let workers_session = Arc::clone(&session);
        std::thread::spawn(move || {
            for stream in listener.incoming().map_while(Result::ok) {
                let session = Arc::clone(&workers_session);
                std::thread::spawn(move || {
                    let _ = serve(stream, &session);
                });
            }
        });

        println!("ready");
        for command in io::stdin().lock().lines() {
            let mut session = session.lock().map_err(|_| "session unavailable")?;
            match command?.as_str() {
                "lock" => {
                    session.host.lock_sessions()?;
                    println!("locked");
                }
                command @ ("unlock" | "switch") => {
                    session.host.lock_sessions()?;
                    session.token = Session::unlock(&session.host, origin, command == "switch")?;
                    println!("unlocked");
                }
                "count" => println!("count {} {}", session.consumptions, session.deliveries),
                _ => return Err("unknown probe control command".into()),
            }
        }
        Ok(())
    }

    fn relay(socket: &Path, allowed: &str, caller: &str) -> io::Result<()> {
        if caller != allowed {
            return Err(io::ErrorKind::PermissionDenied.into());
        }
        let mut socket = UnixStream::connect(socket)?;
        socket.set_read_timeout(Some(TIMEOUT))?;
        let mut input = io::stdin().lock();
        let mut output = io::stdout().lock();
        loop {
            let input = match read_frame(&mut input) {
                Ok(input) => input,
                Err(error) if error.kind() == io::ErrorKind::UnexpectedEof => return Ok(()),
                Err(error) => return Err(error),
            };
            write_frame(&mut socket, &input)?;
            let output_frame = read_frame(&mut socket)?;
            write_frame(&mut output, &output_frame)?;
        }
    }

    pub fn run() -> Result<(), Box<dyn std::error::Error>> {
        let args: Vec<_> = std::env::args().skip(1).collect();
        match args.as_slice() {
            [mode, path, origin] if mode == "fixture" => {
                let mut file = std::fs::OpenOptions::new()
                    .write(true)
                    .create_new(true)
                    .open(path)?;
                write_fixture(origin, false, &mut file)
            }
            [mode, socket, origin] if mode == "core" => run_core(Path::new(socket), origin),
            [mode, socket, allowed, caller] if mode == "relay" => {
                relay(Path::new(socket), allowed, caller).map_err(Into::into)
            }
            _ => Err("invalid autofill probe invocation".into()),
        }
    }
}

#[cfg(target_os = "macos")]
fn main() -> std::process::ExitCode {
    if macos::run().is_ok() {
        std::process::ExitCode::SUCCESS
    } else {
        eprintln!("Chrome autofill probe process failed");
        std::process::ExitCode::FAILURE
    }
}
