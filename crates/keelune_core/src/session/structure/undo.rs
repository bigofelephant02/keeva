//! Reversible structure changes recorded only after the transaction reads them back.
use super::{Error, GroupId, Object, bin, under};

use crate::session::Token;
use keepass::{
    Database,
    db::{Group, Times},
};
use std::collections::VecDeque;

const MAX_RECORDS: usize = 32;
type Version = [u8; 32];

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Direction {
    Undo,
    Redo,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub(in crate::session) enum Change {
    Create {
        id: GroupId,
        parent: GroupId,
        group: Box<Group>,
    },
    Rename {
        group: GroupId,
        before: Name,
        after: Name,
    },
    Relocate {
        object: Object,
        before: Position,
        after: Position,
    },
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub(in crate::session) struct Name {
    pub(super) text: String,
    pub(super) times: Times,
}

#[derive(Clone, Debug, PartialEq, Eq)]
pub(in crate::session) struct Position {
    slot: usize,
    parent: GroupId,
    previous: Option<GroupId>,
    times: Times,
}

impl Position {
    pub(super) fn read(db: &Database, object: Object) -> Result<Self, Error> {
        let parent = object.parent(db).ok_or(Error::Missing)?;
        let group = db.group(parent).ok_or(Error::Missing)?;
        let (slot, times) = match object {
            Object::Entry(id) => (
                group.entry_ids().position(|entry| entry == id),
                db.entry(id).ok_or(Error::Missing)?.times.clone(),
            ),
            Object::Group(id) => (
                group
                    .group_ids()
                    .filter(|group| Some(*group) != bin(db))
                    .position(|group| group == id),
                db.group(id).ok_or(Error::Missing)?.times.clone(),
            ),
        };
        Ok(Self {
            slot: slot.ok_or(Error::Missing)?,
            parent,
            previous: object.previous_parent(db),
            times,
        })
    }
}

impl Change {
    fn apply(&self, db: &mut Database, direction: Direction) -> Result<(), Error> {
        match self {
            Self::Create { id, parent, group } => match direction {
                Direction::Undo => {
                    if db
                        .group(*id)
                        .is_none_or(|current| &*current != group.as_ref())
                        || db.deleted_objects.contains_key(&id.uuid())
                        || !db.delete_group_permanently(*id)
                    {
                        return Err(Error::Changed);
                    }
                    db.deleted_objects.remove(&id.uuid());
                }
                Direction::Redo => {
                    Object::Group(*parent).assert_active(db)?;
                    let mut parent = db.group_mut(*parent).ok_or(Error::Missing)?;
                    let mut created = parent.add_group_with_id(*id).map_err(|_| Error::Changed)?;
                    *created = group.as_ref().clone();
                }
            },
            Self::Rename {
                group,
                before,
                after,
            } => {
                let (from, to) = sides(direction, before, after);
                Object::Group(*group).assert_active(db)?;
                let mut group = db.group_mut(*group).ok_or(Error::Missing)?;
                if group.name != from.text
                    || group.times.last_modification != from.times.last_modification
                {
                    return Err(Error::Changed);
                }
                group.name.clone_from(&to.text);
                group.times.last_modification = to.times.last_modification;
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
                let placed = match object {
                    Object::Entry(id) => db.place_entries_exact(&[(*id, to.parent, to.slot)], &[]),
                    Object::Group(id) => {
                        db.place_groups_exact(&[(*id, to.parent, to.slot)], bin(db), &[])
                    }
                };
                if !placed {
                    return Err(Error::IllegalDestination);
                }
                match object {
                    Object::Entry(id) => {
                        db.restore_entry_previous_parent(*id, to.previous);
                        db.entry_mut(*id)
                            .ok_or(Error::Missing)?
                            .times
                            .location_changed = to.times.location_changed;
                    }
                    Object::Group(id) => {
                        db.restore_group_previous_parent(*id, to.previous);
                        db.group_mut(*id)
                            .ok_or(Error::Missing)?
                            .times
                            .location_changed = to.times.location_changed;
                    }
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

pub struct UndoState {
    pub reference: Token,
    pub can_undo: bool,
    pub can_redo: bool,
}

#[derive(Clone)]
pub(in crate::session) struct Replay {
    pub reference: Token,
    pub direction: Direction,
    change: Change,
}

impl Replay {
    pub(in crate::session) fn apply(&self, db: &mut Database) -> Result<(), super::CommandError> {
        self.change.apply(db, self.direction)?;
        Ok(())
    }

    pub(in crate::session) fn target(
        &self,
        db: &Database,
        session: &str,
    ) -> (Option<String>, Option<String>) {
        let target = match &self.change {
            Change::Create { id, .. } if self.direction == Direction::Redo => {
                Some(Object::Group(*id))
            }
            Change::Create { .. } => None,
            Change::Rename { group, .. } => Some(Object::Group(*group)),
            Change::Relocate { object, .. } => Some(*object),
        };
        match target {
            Some(Object::Entry(id)) => (
                Some(format!("{session}/{}", id.uuid())),
                db.entry(id)
                    .map(|entry| entry.parent().id().uuid().to_string()),
            ),
            Some(Object::Group(id)) => (None, Some(id.uuid().to_string())),
            None => (None, None),
        }
    }
}

#[derive(Default)]
pub(in crate::session) struct Ledger {
    version: Option<Version>,
    undo: VecDeque<Change>,
    redo: VecDeque<Change>,
}

impl Ledger {
    pub(in crate::session) fn clear(&mut self) {
        *self = Self::default();
    }

    pub(in crate::session) fn state(
        &self,
        reference: Token,
        version: Option<Version>,
    ) -> UndoState {
        let matches = version.is_some() && version == self.version;
        UndoState {
            reference,
            can_undo: matches && !self.undo.is_empty(),
            can_redo: matches && !self.redo.is_empty(),
        }
    }

    pub(in crate::session) fn plan(
        &self,
        reference: Token,
        version: Version,
        direction: Direction,
    ) -> Option<Replay> {
        if self.version != Some(version) {
            return None;
        }
        let change = match direction {
            Direction::Undo => self.undo.back(),
            Direction::Redo => self.redo.back(),
        }?;
        Some(Replay {
            reference,
            direction,
            change: change.clone(),
        })
    }

    pub(in crate::session) fn advance(&mut self, before: Version, after: Version) {
        if self.version != Some(before) {
            self.clear();
        }
        self.version = Some(after);
    }

    pub(in crate::session) fn record(&mut self, before: Version, after: Version, change: Change) {
        self.advance(before, after);
        if self.undo.len() == MAX_RECORDS {
            self.undo.pop_front();
        }
        self.undo.push_back(change);
        self.redo.clear();
    }

    pub(in crate::session) fn replay_verified(
        &mut self,
        replay: &Replay,
        before: Version,
        after: Version,
    ) {
        let (from, to) = match replay.direction {
            Direction::Undo => (&mut self.undo, &mut self.redo),
            Direction::Redo => (&mut self.redo, &mut self.undo),
        };
        if self.version != Some(before) || from.back() != Some(&replay.change) {
            self.clear();
            return;
        }
        if let Some(change) = from.pop_back() {
            to.push_back(change);
            self.version = Some(after);
        }
    }
}

#[cfg(test)]
#[test]
fn trash_inverse_preserves_the_original_group_metadata() {
    use super::{ensure_bin, is_recycled, move_object};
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
        before: before.clone(),
        after: after.clone(),
    };
    change.apply(&mut db, Direction::Undo).unwrap();
    assert!(!is_recycled(&db, object.group(&db).unwrap()));
    assert_eq!(Position::read(&db, object).unwrap(), before);
    change.apply(&mut db, Direction::Redo).unwrap();
    assert_eq!(Position::read(&db, object).unwrap(), after);
}
