use keepass::{Database, DatabaseKey, config::KdfConfig, db::fields};
use keeva_core::{AccessIntent, AccessPhase, Core, Event, Reply, Zeroizing};
use tempfile::TempDir;

mod fake;
pub use fake::FakePlatform;
mod fake_http;
#[allow(unused_imports)]
pub use fake_http::FakeHttp;
use keeva_core::{Effect, Outcome};
use keeva_platform::execute_effect;
use std::collections::VecDeque;
use std::sync::{
    Arc,
    atomic::{AtomicU64, Ordering},
};

#[derive(Default)]
struct FixedClock(AtomicU64);

impl keeva_core::Clock for FixedClock {
    fn wall_ms(&self) -> u64 {
        self.0.load(Ordering::SeqCst)
    }
    fn monotonic_ms(&self) -> u64 {
        self.0.load(Ordering::SeqCst)
    }
}

pub fn run_effect(
    core: &Core,
    platform: &mut FakePlatform,
    effect: Effect,
) -> (Option<Outcome>, Option<u64>) {
    if let Effect::AtomicReplace { token, .. }
    | Effect::WriteNewFile { token, .. }
    | Effect::LocalIpcSend { token, .. }
    | Effect::ClipboardWrite { token, .. }
    | Effect::OpenUrl { token, .. }
    | Effect::KeychainPut { token, .. } = &effect
        && !core.claim_effect(*token)
    {
        return (None, None);
    }
    match effect {
        Effect::LocalIpcListen { token, endpoint } => (
            Some(Outcome::LocalIpcListening {
                token,
                result: platform.local_ipc_listen(&endpoint),
            }),
            None,
        ),
        Effect::LocalIpcStop { token, endpoint } => (
            Some(Outcome::LocalIpcStopped {
                token,
                result: platform.local_ipc_stop(&endpoint),
            }),
            None,
        ),
        Effect::LocalIpcSend {
            token,
            connection_id,
            bytes,
        } => (
            Some(Outcome::LocalIpcSent {
                token,
                result: platform.local_ipc_send(&connection_id, bytes),
            }),
            None,
        ),
        Effect::LocalIpcClose {
            token,
            connection_id,
        } => (
            Some(Outcome::LocalIpcClosed {
                token,
                result: platform.local_ipc_close(&connection_id),
            }),
            None,
        ),
        other => execute_effect(platform, other),
    }
}

pub fn drive(
    core: &Core,
    platform: &mut FakePlatform,
    reply: Reply,
    now: u64,
) -> (Vec<Event>, Option<u64>) {
    drive_with(core, platform, reply, now, |_| None)
}

pub fn drive_with(
    core: &Core,
    platform: &mut FakePlatform,
    reply: Reply,
    now: u64,
    mut fault: impl FnMut(&Effect) -> Option<Outcome>,
) -> (Vec<Event>, Option<u64>) {
    assert!(
        reply.http_tasks.is_empty(),
        "OS-only driver received an HTTP task"
    );
    let mut events = reply.events;
    let mut queue = VecDeque::from(reply.effects);
    let mut wake = None;
    while let Some(effect) = queue.pop_front() {
        let (outcome, at) = match fault(&effect) {
            Some(outcome) => (Some(outcome), None),
            None => run_effect(core, platform, effect),
        };
        if at.is_some() {
            wake = at;
        }
        if let Some(outcome) = outcome {
            let reply = core.report(outcome, now);
            assert!(
                reply.http_tasks.is_empty(),
                "OS-only driver received an HTTP task"
            );
            queue.extend(reply.effects);
            events.extend(reply.events);
        }
    }
    (events, wake)
}

pub const PASSWORD: &str = "synthetic-fixture-only";
pub const SENTINEL: &str = "SYNTHETIC_SENTINEL";

pub fn synthetic_vault() -> Vec<u8> {
    let mut db = Database::new();
    db.config.kdf_config = KdfConfig::Aes { rounds: 10 };
    {
        let mut root = db.root_mut();
        let mut e = root.add_entry();
        e.set_unprotected(fields::TITLE, "Synthetic mail");
        e.set_unprotected(fields::USERNAME, "synthetic-user");
        e.set_protected(fields::PASSWORD, SENTINEL);
        let mut g = root.add_group();
        g.name = "Work".into();
        g.add_entry()
            .set_unprotected(fields::TITLE, "Synthetic VPN");
    }
    let mut out = vec![];
    db.save(&mut out, DatabaseKey::new().with_password(PASSWORD))
        .unwrap();
    out
}

pub struct Fixture {
    pub config: keeva_core::CoreConfig,
    pub core: Core,
    pub platform: FakePlatform,
    pub dir: TempDir,
}

impl Fixture {
    pub fn new() -> Self {
        Self::with_config(keeva_core::CoreConfig::default())
    }
    pub fn with_config(config: keeva_core::CoreConfig) -> Self {
        let mut fixture = Self {
            core: Core::with_config_and_clock(config.clone(), Arc::new(FixedClock::default())),
            config,
            platform: FakePlatform::default(),
            dir: tempfile::tempdir().unwrap(),
        };
        fixture
            .platform
            .add_file("/syn/a.kdbx", &synthetic_vault(), true);
        fixture.platform.add_file("/syn/not.kdbx", b"invalid", true);
        fixture.restart();
        fixture
    }
    pub fn restart(&mut self) {
        self.core =
            Core::with_config_and_clock(self.config.clone(), Arc::new(FixedClock::default()));
        self.run(self.core.start(self.dir.path().into()));
    }
    pub fn run(&mut self, reply: Reply) -> (Vec<Event>, Option<u64>) {
        drive(&self.core, &mut self.platform, reply, 0)
    }
    pub fn select(&mut self, path: &str) {
        self.platform.set_next_open(Some(path));
        self.run(self.core.submit_access_at(AccessIntent::OpenFile, 0));
    }
    pub fn open(&mut self, path: &str) -> String {
        self.select(path);
        let view = self.core.access_view();
        assert_eq!(view.phase, AccessPhase::Locked);
        view.target.unwrap().id
    }
    pub fn unlock(&mut self, id: &str, password: &str) -> (Vec<Event>, Option<u64>) {
        self.run(self.core.submit_access_at(
            AccessIntent::UnlockWithPassword {
                id: id.to_owned(),
                secret: Zeroizing::new(password.to_owned()),
            },
            0,
        ))
    }
}

pub fn entries(
    core: &Core,
    session: &str,
    scope: &keeva_core::workspace::Scope,
) -> Result<Vec<keeva_core::workspace::Row>, keeva_core::OpenError> {
    use keeva_core::workspace::{Order, Query};
    core.workspace_browse(
        session,
        Query {
            scope,
            text: "",
            order: Order::Title,
            descending: false,
            selected: None,
        },
    )
    .map(|p| p.entries)
}
