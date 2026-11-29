use super::{Error, GroupId, Object, is_recycled, rename_group, under};
use crate::kdbx::writer::{CertifiedSource, PreparedCandidate, WriteError};
use keepass::Database;
use sha2::{Digest, Sha256};
use std::collections::VecDeque;

const MAX_RECORDS: usize = 32;
type Version = [u8; 32];

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
enum Direction {
    Undo,
    Redo,
}

#[derive(Clone, Debug, PartialEq, Eq)]
enum Change {
    Rename {
        group: GroupId,
        before: String,
        after: String,
    },
    Relocate {
        object: Object,
        before: Position,
        after: Position,
    },
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
struct Position {
    parent: GroupId,
    previous: Option<GroupId>,
}

impl Position {
    fn read(db: &Database, object: Object) -> Result<Self, Error> {
        Ok(Self {
            parent: object.parent(db).ok_or(Error::Missing)?,
            previous: object.previous_parent(db),
        })
    }
}

impl Change {
    fn apply(&self, db: &mut Database, direction: Direction) -> Result<(), Error> {
        match self {
            Self::Rename {
                group,
                before,
                after,
            } => {
                let (from, to) = sides(direction, before, after);
                if db.group(*group).is_none_or(|group| &group.name != from) {
                    return Err(Error::Changed);
                }
                rename_group(db, *group, to)?;
            }
            Self::Relocate {
                object,
                before,
                after,
            } => {
                let (from, to) = sides(direction, before, after);
                if Position::read(db, *object)? != *from {
                    return Err(Error::Changed);
                }
                object.check_movable(db)?;
                if db.group(to.parent).is_none()
                    || matches!(object, Object::Group(id) if under(db, to.parent, *id))
                    || to
                        .previous
                        .is_some_and(|previous| db.group(previous).is_none())
                {
                    return Err(Error::IllegalDestination);
                }
                // An inverse can cross the recycle boundary. The saved position
                // is authoritative; confirmation for permanent deletion is separate.
                object.relocate(db, to.parent)?;
                match object {
                    Object::Entry(id) => db.restore_entry_previous_parent(*id, to.previous),
                    Object::Group(id) => db.restore_group_previous_parent(*id, to.previous),
                }
            }
        }
        Ok(())
    }
}

fn sides<'a, T>(direction: Direction, before: &'a T, after: &'a T) -> (&'a T, &'a T) {
    match direction {
        Direction::Undo => (after, before),
        Direction::Redo => (before, after),
    }
}

struct Pending {
    token: u64,
    direction: Direction,
    candidate: Version,
}

struct Ledger {
    version: Version,
    undo: VecDeque<Change>,
    redo: VecDeque<Change>,
    sequence: u64,
    pending: Option<Pending>,
}

impl Ledger {
    fn new(version: Version) -> Self {
        Self {
            version,
            undo: VecDeque::new(),
            redo: VecDeque::new(),
            sequence: 0,
            pending: None,
        }
    }

    fn record_published(
        &mut self,
        before: Version,
        after: Version,
        change: Change,
    ) -> Result<(), Error> {
        if self.pending.is_some() || self.version != before || before == after {
            return Err(Error::Changed);
        }
        if self.undo.len() == MAX_RECORDS {
            self.undo.pop_front();
        }
        self.undo.push_back(change);
        self.redo.clear();
        self.version = after;
        Ok(())
    }

    fn prepare(
        &mut self,
        direction: Direction,
        encrypted: &[u8],
        password: &[u8; 32],
        keyfile: Option<&str>,
    ) -> Result<(u64, PreparedCandidate), WriteError> {
        if self.pending.is_some() || fingerprint(encrypted) != self.version {
            return Err(WriteError::SourceChanged);
        }
        let change = match direction {
            Direction::Undo => self.undo.back(),
            Direction::Redo => self.redo.back(),
        }
        .ok_or(WriteError::Edit)?;
        let source = CertifiedSource::open(encrypted, password, keyfile)?;
        let candidate =
            source.prepare(|db| change.apply(db, direction).map_err(|_| WriteError::Edit))?;
        let token = self
            .sequence
            .checked_add(1)
            .ok_or(WriteError::ResourceLimit)?;
        self.sequence = token;
        self.pending = Some(Pending {
            token,
            direction,
            candidate: fingerprint(candidate.encrypted_bytes()),
        });
        Ok((token, candidate))
    }

    fn resolve(&mut self, token: u64, verified: Option<Version>) -> Result<(), Error> {
        let pending = self
            .pending
            .as_ref()
            .filter(|result| result.token == token)
            .ok_or(Error::Changed)?;
        if verified.is_some_and(|version| version != pending.candidate) {
            return Err(Error::Changed);
        }
        let direction = pending.direction;
        self.pending = None;
        let Some(version) = verified else {
            return Ok(());
        };
        let (from, to) = match direction {
            Direction::Undo => (&mut self.undo, &mut self.redo),
            Direction::Redo => (&mut self.redo, &mut self.undo),
        };
        to.push_back(from.pop_back().ok_or(Error::Changed)?);
        self.version = version;
        Ok(())
    }
}

fn fingerprint(bytes: &[u8]) -> Version {
    Sha256::digest(bytes).into()
}

#[test]
fn undo_conflict_does_not_advance_and_redo_requires_the_acknowledged_candidate() {
    use keepass::{DatabaseKey, config::KdfConfig};
    let secret = "synthetic-undo-only";
    let digest = super::super::password_digest(secret);
    let mut db = Database::new();
    db.config.kdf_config = KdfConfig::Aes { rounds: 10 };
    let group = {
        let mut root = db.root_mut();
        let mut group = root.add_group();
        group.name = "Before".into();
        group.id()
    };
    let encode = |db: &Database| {
        let mut bytes = Vec::new();
        db.save(&mut bytes, DatabaseKey::new().with_password(secret))
            .unwrap();
        bytes
    };
    let original = encode(&db);
    let mut ledger = Ledger::new(fingerprint(&original));
    rename_group(&mut db, group, "After").unwrap();
    let renamed = encode(&db);
    ledger
        .record_published(
            fingerprint(&original),
            fingerprint(&renamed),
            Change::Rename {
                group,
                before: "Before".into(),
                after: "After".into(),
            },
        )
        .unwrap();
    let (first, _) = ledger
        .prepare(Direction::Undo, &renamed, &digest, None)
        .unwrap();
    assert_eq!(
        ledger.resolve(first, Some(fingerprint(&original))),
        Err(Error::Changed)
    );
    ledger.resolve(first, None).unwrap();
    let (second, reversed) = ledger
        .prepare(Direction::Undo, &renamed, &digest, None)
        .unwrap();
    assert_eq!(
        ledger.resolve(first, Some(fingerprint(reversed.encrypted_bytes()))),
        Err(Error::Changed)
    );
    ledger
        .resolve(second, Some(fingerprint(reversed.encrypted_bytes())))
        .unwrap();
    assert!(matches!(
        ledger.prepare(Direction::Redo, &renamed, &digest, None),
        Err(WriteError::SourceChanged)
    ));
    let (third, repeated) = ledger
        .prepare(Direction::Redo, reversed.encrypted_bytes(), &digest, None)
        .unwrap();
    ledger
        .resolve(third, Some(fingerprint(repeated.encrypted_bytes())))
        .unwrap();
    let final_db = Database::open(
        &mut repeated.encrypted_bytes(),
        DatabaseKey::new().with_password(secret),
    )
    .unwrap();
    assert_eq!(final_db.group(group).unwrap().name, "After");
}

#[test]
fn trash_inverse_preserves_the_original_group_metadata() {
    use super::{ensure_bin, move_object};
    let mut db = Database::new();
    let object = Object::Entry(db.root_mut().add_entry().id());
    let folder = db.root_mut().add_group().id();
    move_object(&mut db, object, folder).unwrap();
    let before = Position::read(&db, object).unwrap();
    let bin = ensure_bin(&mut db).unwrap();
    object.relocate(&mut db, bin).unwrap();
    let after = Position::read(&db, object).unwrap();
    let change = Change::Relocate {
        object,
        before,
        after,
    };
    change.apply(&mut db, Direction::Undo).unwrap();
    assert!(!is_recycled(&db, object.group(&db).unwrap()));
    assert_eq!(Position::read(&db, object).unwrap(), before);
    change.apply(&mut db, Direction::Redo).unwrap();
    assert_eq!(Position::read(&db, object).unwrap(), after);
}
