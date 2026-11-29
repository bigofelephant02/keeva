//! Structural mutations for a certified KDBX candidate. The live model is immutable.
#[cfg(test)]
use keepass::db::Times;
use keepass::{
    Database,
    db::{EntryId, GroupId},
};
use sha2::{Digest, Sha256};

use crate::view::bin;

mod commands;
pub(super) use commands::Pending;
pub use commands::{
    Action, CommandError, Decision, Destination, DestinationChoice, DestinationPage, Intent,
    ObjectRef, Preview, Validated,
};
#[cfg(test)]
mod undo;

const MAX_TREE_NODES: usize = 100_000;

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
enum Error {
    Missing,
    #[cfg(test)]
    IllegalDestination,
    ProtectedGroup,
    Recycled,
    NotRecycled,
    #[cfg(test)]
    UnexpectedDestination,
    #[cfg(test)]
    ChooseDestination,
    InvalidName,
    #[cfg(test)]
    ConfirmationRequired,
    #[cfg(test)]
    Changed,
    Empty,
    Limit,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
enum Object {
    Entry(EntryId),
    Group(GroupId),
}

impl Object {
    fn group(self, db: &Database) -> Result<GroupId, Error> {
        match self {
            Self::Entry(id) => db.entry(id).map(|entry| entry.parent().id()),
            Self::Group(id) => db.group(id).map(|group| group.id()),
        }
        .ok_or(Error::Missing)
    }

    fn parent(self, db: &Database) -> Option<GroupId> {
        match self {
            Self::Entry(id) => db.entry(id).map(|entry| entry.parent().id()),
            Self::Group(id) => db.group(id)?.parent().map(|parent| parent.id()),
        }
    }

    fn previous_parent(self, db: &Database) -> Option<GroupId> {
        match self {
            Self::Entry(id) => db.entry(id)?.previous_parent().map(|parent| parent.id()),
            Self::Group(id) => db.group(id)?.previous_parent().map(|parent| parent.id()),
        }
    }

    fn assert_active(self, db: &Database) -> Result<(), Error> {
        let group = self.group(db)?;
        if is_recycled(db, group) {
            return Err(Error::Recycled);
        }
        Ok(())
    }

    fn check_movable(self, db: &Database) -> Result<(), Error> {
        if let Self::Group(id) = self
            && (id == db.root().id() || bin(db).is_some_and(|bin| under(db, bin, id)))
        {
            return Err(Error::ProtectedGroup);
        }
        Ok(())
    }

    #[cfg(test)]
    fn relocate(self, db: &mut Database, destination: GroupId) -> Result<bool, Error> {
        if self.parent(db) == Some(destination) {
            return Ok(false);
        }
        match self {
            Self::Entry(id) => {
                let mut entry = db.entry_mut(id).ok_or(Error::Missing)?;
                entry
                    .move_to(destination)
                    .map_err(|_| Error::IllegalDestination)?;
                entry.times.location_changed = Some(Times::now());
            }
            Self::Group(id) => {
                let mut group = db.group_mut(id).ok_or(Error::Missing)?;
                group
                    .move_to(destination)
                    .map_err(|_| Error::IllegalDestination)?;
                group.times.location_changed = Some(Times::now());
            }
        }
        Ok(true)
    }
}

fn under(db: &Database, id: GroupId, ancestor: GroupId) -> bool {
    std::iter::successors(Some(id), |id| {
        db.group(*id)?.parent().map(|group| group.id())
    })
    .take(MAX_TREE_NODES)
    .any(|id| id == ancestor)
}

fn is_recycled(db: &Database, group: GroupId) -> bool {
    bin(db).is_some_and(|bin| under(db, group, bin))
}

fn destination_is_legal(db: &Database, target: Object, destination: GroupId) -> bool {
    db.group(destination).is_some()
        && !is_recycled(db, destination)
        && match target {
            Object::Group(id) => !under(db, destination, id),
            Object::Entry(_) => true,
        }
}

fn validate_name(name: &str) -> Result<(), Error> {
    if name.trim().is_empty() || name.len() > 4096 || name.contains('\0') {
        return Err(Error::InvalidName);
    }
    Ok(())
}

#[cfg(test)]
fn create_group(db: &mut Database, id: GroupId, parent: GroupId, name: &str) -> Result<(), Error> {
    validate_name(name)?;
    Object::Group(parent).assert_active(db)?;
    let mut parent = db.group_mut(parent).ok_or(Error::Missing)?;
    let mut group = parent.add_group_with_id(id).map_err(|_| Error::Changed)?;
    group.name = name.to_owned();
    Ok(())
}

#[cfg(test)]
fn rename_group(db: &mut Database, id: GroupId, name: &str) -> Result<bool, Error> {
    validate_name(name)?;
    Object::Group(id).assert_active(db)?;
    let mut group = db.group_mut(id).ok_or(Error::Missing)?;
    if group.name == name {
        return Ok(false);
    }
    group.name = name.to_owned();
    group.times.last_modification = Some(Times::now());
    Ok(true)
}

#[cfg(test)]
fn move_object(db: &mut Database, target: Object, destination: GroupId) -> Result<bool, Error> {
    target.assert_active(db)?;
    target.check_movable(db)?;
    if !destination_is_legal(db, target, destination) {
        return Err(Error::IllegalDestination);
    }
    target.relocate(db, destination)
}

fn restore_location(db: &Database, target: Object) -> Result<Option<GroupId>, Error> {
    let group = target.group(db)?;
    let bin = bin(db)
        .filter(|id| under(db, group, *id))
        .ok_or(Error::NotRecycled)?;
    target.check_movable(db)?;
    let current_parent = target.parent(db).ok_or(Error::Missing)?;
    // Only direct children were individually moved into the recycle bin.
    // Objects still inside a recycled group retain that group's actual identity.
    let original = if current_parent == bin {
        target.previous_parent(db)
    } else {
        Some(current_parent)
    };
    Ok(original.filter(|destination| destination_is_legal(db, target, *destination)))
}

#[cfg(test)]
fn restore(db: &mut Database, target: Object, selection: Option<GroupId>) -> Result<(), Error> {
    let destination = match (restore_location(db, target)?, selection) {
        (Some(original), None) => original,
        (Some(_), Some(_)) => return Err(Error::UnexpectedDestination),
        (None, None) => return Err(Error::ChooseDestination),
        (None, Some(selection)) if destination_is_legal(db, target, selection) => selection,
        (None, Some(_)) => return Err(Error::IllegalDestination),
    };
    target.relocate(db, destination)?;
    Ok(())
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
enum Removal {
    Trash(Object),
    Delete(Object),
    EmptyBin(GroupId),
}

#[derive(Clone, Copy, Default, Debug, PartialEq, Eq)]
pub struct Impact {
    pub entries: usize,
    pub groups: usize,
}

#[derive(Debug, PartialEq, Eq)]
struct RemovalPlan {
    action: Removal,
    // For a group action the group's own ID is implicit. These counts are all
    // descendants, including groups deeper than the visible navigation.
    impact: Impact,
    needs_confirmation: bool,
    source_version: [u8; 32],
    objects: [u8; 32],
}

fn preview_removal(
    db: &Database,
    source_version: [u8; 32],
    target: Option<Object>,
) -> Result<RemovalPlan, Error> {
    let action = match target {
        Some(target) => {
            let group = target.group(db)?;
            target.check_movable(db)?;
            if is_recycled(db, group) || db.meta.recyclebin_enabled == Some(false) {
                Removal::Delete(target)
            } else {
                if db.meta.recyclebin_uuid == Some(db.root().id().uuid()) {
                    return Err(Error::ProtectedGroup);
                }
                Removal::Trash(target)
            }
        }
        None => Removal::EmptyBin(bin(db).ok_or(Error::Missing)?),
    };
    let (impact, objects) = impact(db, action)?;
    if matches!(action, Removal::EmptyBin(_)) && impact == Impact::default() {
        return Err(Error::Empty);
    }
    let needs_confirmation = match action {
        Removal::Trash(Object::Entry(_)) => false,
        Removal::Trash(Object::Group(_)) => impact != Impact::default(),
        Removal::Delete(_) | Removal::EmptyBin(_) => true,
    };
    Ok(RemovalPlan {
        action,
        impact,
        needs_confirmation,
        source_version,
        objects,
    })
}

fn impact(db: &Database, action: Removal) -> Result<(Impact, [u8; 32]), Error> {
    let mut hash = Sha256::new();
    let mut impact = Impact::default();
    let root = match action {
        Removal::Trash(Object::Entry(id)) | Removal::Delete(Object::Entry(id)) => {
            let entry = db.entry(id).ok_or(Error::Missing)?;
            hash.update(id.uuid().as_bytes());
            hash.update(entry.parent().id().uuid().as_bytes());
            impact.entries = 1;
            return Ok((impact, hash.finalize().into()));
        }
        Removal::Trash(Object::Group(id))
        | Removal::Delete(Object::Group(id))
        | Removal::EmptyBin(id) => id,
    };
    let mut stack = vec![root];
    while let Some(id) = stack.pop() {
        let group = db.group(id).ok_or(Error::Missing)?;
        hash.update([0]);
        hash.update(id.uuid().as_bytes());
        if let Some(parent) = group.parent() {
            hash.update(parent.id().uuid().as_bytes());
        } else {
            hash.update([0; 16]);
        }
        impact.groups += usize::from(id != root);
        for entry in group.entry_ids() {
            hash.update([1]);
            hash.update(entry.uuid().as_bytes());
            impact.entries += 1;
        }
        if impact.entries + impact.groups >= MAX_TREE_NODES {
            return Err(Error::Limit);
        }
        stack.extend(group.group_ids());
    }
    Ok((impact, hash.finalize().into()))
}

#[cfg(test)]
fn apply_removal(
    db: &mut Database,
    source_version: [u8; 32],
    plan: RemovalPlan,
    confirmed: bool,
) -> Result<(), Error> {
    if source_version != plan.source_version {
        return Err(Error::Changed);
    }
    let target = match plan.action {
        Removal::Trash(target) | Removal::Delete(target) => Some(target),
        Removal::EmptyBin(_) => None,
    };
    if preview_removal(db, source_version, target)? != plan {
        return Err(Error::Changed);
    }
    if plan.needs_confirmation && !confirmed {
        return Err(Error::ConfirmationRequired);
    }
    let deleted = match plan.action {
        Removal::Trash(target) => {
            let destination = ensure_bin(db)?;
            target.relocate(db, destination)?;
            return Ok(());
        }
        Removal::Delete(Object::Entry(id)) => db.delete_entry_permanently(id),
        Removal::Delete(Object::Group(id)) => db.delete_group_permanently(id),
        Removal::EmptyBin(id) => db.delete_group_contents_permanently(id),
    };
    if !deleted {
        return Err(Error::Changed);
    }
    Ok(())
}

#[cfg(test)]
fn ensure_bin(db: &mut Database) -> Result<GroupId, Error> {
    if let Some(id) = bin(db) {
        return Ok(id);
    }
    if db.iter_all_entries().count() + db.iter_all_groups().count() >= MAX_TREE_NODES {
        return Err(Error::Limit);
    }
    let id = {
        let mut root = db.root_mut();
        let mut bin = root.add_group();
        bin.name = "回收站".into();
        bin.id()
    };
    db.meta.recyclebin_uuid = Some(id.uuid());
    db.meta.recyclebin_enabled = Some(true);
    db.meta.recyclebin_changed = Some(Times::now());
    Ok(id)
}

#[cfg(test)]
mod tests;
