use keelune_core::{AccessIntent, AccessPhase, Core, Event, Reply, Zeroizing};
use keelune_platform::{FakePlatform, drive};
use keepass::{Database, DatabaseKey, config::KdfConfig, db::fields};
use tempfile::TempDir;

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
    pub core: Core,
    pub platform: FakePlatform,
    pub dir: TempDir,
    make_core: fn() -> Core,
}

impl Fixture {
    pub fn new() -> Self {
        Self::with_core(Core::new)
    }

    pub fn with_core(make_core: fn() -> Core) -> Self {
        let mut fixture = Self {
            core: make_core(),
            platform: FakePlatform::default(),
            dir: tempfile::tempdir().unwrap(),
            make_core,
        };
        fixture
            .platform
            .files
            .insert("/syn/a.kdbx".into(), synthetic_vault());
        fixture
            .platform
            .files
            .insert("/syn/not.kdbx".into(), b"invalid".to_vec());
        fixture.restart();
        fixture
    }
    pub fn restart(&mut self) {
        self.core = (self.make_core)();
        self.run(self.core.start(self.dir.path().into()));
    }
    pub fn run(&mut self, reply: Reply) -> (Vec<Event>, Option<u64>) {
        drive(&self.core, &mut self.platform, reply, 0)
    }
    pub fn select(&mut self, path: &str) {
        self.platform.next_pick = Some(path.into());
        self.run(self.core.submit_access(AccessIntent::OpenFile));
    }
    pub fn open(&mut self, path: &str) -> String {
        self.select(path);
        let view = self.core.access_view();
        assert_eq!(view.phase, AccessPhase::Locked);
        view.target.unwrap().id
    }
    pub fn unlock(&mut self, id: &str, password: &str) -> (Vec<Event>, Option<u64>) {
        self.run(self.core.submit_access(AccessIntent::UnlockWithPassword {
            id: id.to_owned(),
            secret: Zeroizing::new(password.to_owned()),
        }))
    }
}

pub fn entries(
    core: &Core,
    session: &str,
    scope: &keelune_core::workspace::Scope,
) -> Result<Vec<keelune_core::workspace::Row>, keelune_core::OpenError> {
    use keelune_core::workspace::{Order, Query};
    core.workspace_browse(
        session,
        Query {
            scope,
            text: "",
            order: Order::Title,
            descending: false,
            page: 0,
            selected: None,
        },
    )
    .map(|p| p.entries)
}
