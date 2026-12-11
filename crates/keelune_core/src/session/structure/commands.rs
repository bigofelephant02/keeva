//! Session-owned previews. Obtaining or validating a preview does not change a vault.
use super::undo::{Change, Name, Position};
use super::{
    Database, Error, GroupId, Impact, Object, Removal, RemovalPlan, apply_removal, create_group,
    destination_is_legal, move_object, preview_removal, rename_group, restore, restore_location,
    validate_name,
};
use crate::session::{
    Core, OpenError, State, Token, Unlocked,
    workspace::{WriteRestriction, entry_ref, group_id, unlocked, unlocked_mut, write_restriction},
};

pub enum ObjectRef<'a> {
    Entry(&'a str),
    Group(&'a str),
}

pub enum Intent<'a> {
    CreateGroup { parent: &'a str, name: &'a str },
    RenameGroup { group: &'a str, name: &'a str },
    Move(ObjectRef<'a>),
    Remove(ObjectRef<'a>),
    Restore(ObjectRef<'a>),
    EmptyRecycle,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Action {
    CreateGroup,
    RenameGroup,
    Move,
    Trash,
    DeletePermanently,
    Restore,
    EmptyRecycle,
    Undo,
    Redo,
}

pub struct Preview {
    pub reference: Token,
    pub action: Action,
    pub impact: Option<Impact>,
    pub needs_confirmation: bool,
    pub destination: Destination,
    pub name: Option<String>,
}

pub enum Destination {
    None,
    Fixed(DestinationChoice),
    Choose,
}

pub struct DestinationChoice {
    pub id: String,
    pub name: String,
    pub is_root: bool,
    pub can_select: bool,
    pub has_children: bool,
}

pub struct DestinationPage {
    pub parent: Option<String>,
    pub current: DestinationChoice,
    pub children: Vec<DestinationChoice>,
}

#[derive(Default)]
pub struct Decision<'a> {
    pub confirmed: bool,
    pub destination: Option<&'a str>,
}

pub struct Validated {
    pub action: Action,
    pub destination: Option<DestinationChoice>,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum CommandError {
    Access(OpenError),
    WriteRestricted(WriteRestriction),
    Expired,
    Missing,
    IllegalDestination,
    ProtectedGroup,
    Recycled,
    NotRecycled,
    UnexpectedDestination,
    ChooseDestination,
    InvalidName,
    ConfirmationRequired,
    NoChanges,
    Empty,
    Limit,
}

impl From<Error> for CommandError {
    fn from(error: Error) -> Self {
        match error {
            Error::Missing => Self::Missing,
            Error::IllegalDestination => Self::IllegalDestination,
            Error::ProtectedGroup => Self::ProtectedGroup,
            Error::Recycled => Self::Recycled,
            Error::NotRecycled => Self::NotRecycled,
            Error::InvalidName => Self::InvalidName,
            Error::Empty => Self::Empty,
            Error::Limit => Self::Limit,
            Error::UnexpectedDestination => Self::UnexpectedDestination,
            Error::ChooseDestination => Self::ChooseDestination,
            Error::ConfirmationRequired => Self::ConfirmationRequired,
            Error::Changed => Self::Expired,
        }
    }
}

#[derive(Clone)]
enum Plan {
    Create {
        parent: GroupId,
        name: String,
    },
    Rename {
        group: GroupId,
        name: String,
    },
    Move(Object),
    Remove(RemovalPlan),
    Restore {
        object: Object,
        original: Option<GroupId>,
    },
}

pub(in crate::session) struct Pending {
    reference: Token,
    snapshot: Token,
    source_version: [u8; 32],
    plan: Plan,
}

/// A validated command removed from the preview slot on starting a transaction.
#[derive(Clone)]
pub(in crate::session) struct Approved {
    pub reference: Token,
    pub snapshot: Token,
    plan: Plan,
    destination: Option<GroupId>,
    created_group: Option<GroupId>,
    source_version: [u8; 32],
}

impl Approved {
    pub(in crate::session) fn reversible(
        &self,
        before: &Database,
        after: &Database,
    ) -> Option<Change> {
        match &self.plan {
            Plan::Create { parent, .. } => {
                let id = self.created_group?;
                let group = after.group(id)?;
                Some(Change::Create {
                    id,
                    parent: *parent,
                    group: Box::new((*group).clone()),
                })
            }
            Plan::Rename { group, .. } => {
                let before = before.group(*group)?;
                let after = after.group(*group)?;
                Some(Change::Rename {
                    group: *group,
                    before: Name {
                        text: before.name.clone(),
                        times: before.times.clone(),
                    },
                    after: Name {
                        text: after.name.clone(),
                        times: after.times.clone(),
                    },
                })
            }
            Plan::Move(object)
            | Plan::Restore { object, .. }
            | Plan::Remove(RemovalPlan {
                action: Removal::Trash(object),
                ..
            }) => Some(Change::Relocate {
                object: *object,
                before: Position::read(before, *object).ok()?,
                after: Position::read(after, *object).ok()?,
            }),
            Plan::Remove(_) => None,
        }
    }

    pub(in crate::session) fn apply(&self, db: &mut Database) -> Result<(), CommandError> {
        match &self.plan {
            Plan::Create { parent, name } => create_group(
                db,
                self.created_group.ok_or(CommandError::Expired)?,
                *parent,
                name,
            )?,
            Plan::Rename { group, name } => {
                if !rename_group(db, *group, name)? {
                    return Err(CommandError::NoChanges);
                }
            }
            Plan::Move(object) => {
                let destination = self.destination.ok_or(CommandError::ChooseDestination)?;
                if !move_object(db, *object, destination)? {
                    return Err(CommandError::NoChanges);
                }
            }
            Plan::Remove(plan) => apply_removal(db, self.source_version, plan.clone(), true)?,
            Plan::Restore { object, original } => {
                let alternative = if original.is_none() {
                    self.destination
                } else {
                    None
                };
                restore(db, *object, alternative)?;
            }
        }
        Ok(())
    }

    pub(in crate::session) fn saved(
        &self,
        db: &Database,
        session: &str,
    ) -> (Action, Option<String>, Option<String>) {
        let target = match &self.plan {
            Plan::Create { .. } => self.created_group.map(Object::Group),
            Plan::Remove(_) => None,
            _ => self.plan.target(),
        };
        let (entry, group) = match target {
            Some(Object::Entry(id)) => (
                Some(format!("{session}/{}", id.uuid())),
                db.entry(id).map(|entry| entry.parent().id()),
            ),
            Some(Object::Group(id)) => (None, Some(id)),
            None => (None, None),
        };
        (
            self.plan.action(),
            entry,
            group.map(|id| id.uuid().to_string()),
        )
    }
}

fn object(vault: &Unlocked, source: ObjectRef<'_>) -> Result<Object, CommandError> {
    match source {
        ObjectRef::Entry(id) => entry_ref(vault, id).map(|entry| Object::Entry(entry.id())),
        ObjectRef::Group(id) => group_id(&vault.database, id).map(Object::Group),
    }
    .map_err(CommandError::Access)
}

fn name(db: &Database, object: Object) -> Option<String> {
    match object {
        Object::Entry(id) => {
            crate::view::plain(db.entry(id)?.fields.get(keepass::db::fields::TITLE))
        }
        Object::Group(id) => Some(db.group(id)?.name.clone()),
    }
}

fn choice(
    db: &Database,
    id: GroupId,
    target: Option<Object>,
) -> Result<DestinationChoice, CommandError> {
    let group = db.group(id).ok_or(CommandError::Missing)?;
    Ok(DestinationChoice {
        id: id.uuid().to_string(),
        name: group.name.clone(),
        is_root: id == db.root().id(),
        can_select: target.is_none_or(|object| object.parent(db) != Some(id)),
        has_children: group
            .group_ids()
            .any(|child| target.is_none_or(|target| destination_is_legal(db, target, child))),
    })
}

impl Plan {
    fn new(
        vault: &Unlocked,
        source_version: [u8; 32],
        intent: Intent<'_>,
    ) -> Result<Self, CommandError> {
        let db = &vault.database;
        Ok(match intent {
            Intent::CreateGroup { parent, name } => {
                validate_name(name)?;
                let parent = group_id(db, parent).map_err(CommandError::Access)?;
                Object::Group(parent).assert_active(db)?;
                Self::Create {
                    parent,
                    name: name.to_owned(),
                }
            }
            Intent::RenameGroup { group, name } => {
                validate_name(name)?;
                let group = group_id(db, group).map_err(CommandError::Access)?;
                Object::Group(group).assert_active(db)?;
                if db.group(group).is_some_and(|group| group.name == name) {
                    return Err(CommandError::NoChanges);
                }
                Self::Rename {
                    group,
                    name: name.to_owned(),
                }
            }
            Intent::Move(reference) => {
                let target = object(vault, reference)?;
                target.assert_active(db)?;
                target.check_movable(db)?;
                Self::Move(target)
            }
            Intent::Remove(reference) => Self::Remove(preview_removal(
                db,
                source_version,
                Some(object(vault, reference)?),
            )?),
            Intent::Restore(reference) => {
                let object = object(vault, reference)?;
                Self::Restore {
                    object,
                    original: restore_location(db, object)?,
                }
            }
            Intent::EmptyRecycle => Self::Remove(preview_removal(db, source_version, None)?),
        })
    }

    fn action(&self) -> Action {
        match self {
            Self::Create { .. } => Action::CreateGroup,
            Self::Rename { .. } => Action::RenameGroup,
            Self::Move(_) => Action::Move,
            Self::Restore { .. } => Action::Restore,
            Self::Remove(plan) => match plan.action {
                Removal::Trash(_) => Action::Trash,
                Removal::Delete(_) => Action::DeletePermanently,
                Removal::EmptyBin(_) => Action::EmptyRecycle,
            },
        }
    }

    fn target(&self) -> Option<Object> {
        match self {
            Self::Rename { group, .. } => Some(Object::Group(*group)),
            Self::Move(object) | Self::Restore { object, .. } => Some(*object),
            Self::Remove(plan) => match plan.action {
                Removal::Trash(object) | Removal::Delete(object) => Some(object),
                Removal::EmptyBin(_) => None,
            },
            Self::Create { .. } => None,
        }
    }

    fn chooser(&self) -> Option<Object> {
        match self {
            Self::Move(target)
            | Self::Restore {
                object: target,
                original: None,
            } => Some(*target),
            _ => None,
        }
    }

    fn fixed_destination(&self) -> Option<GroupId> {
        match self {
            Self::Create { parent, .. } => Some(*parent),
            Self::Restore { original, .. } => *original,
            _ => None,
        }
    }

    fn preview(&self, db: &Database, reference: Token) -> Result<Preview, CommandError> {
        let (impact, needs_confirmation) = match self {
            Self::Remove(plan) => (Some(plan.impact), plan.needs_confirmation),
            _ => (None, false),
        };
        let destination = if self.chooser().is_some() {
            Destination::Choose
        } else if let Some(id) = self.fixed_destination() {
            Destination::Fixed(choice(db, id, None)?)
        } else {
            Destination::None
        };
        let name = match self {
            Self::Create { name, .. } | Self::Rename { name, .. } => Some(name.clone()),
            _ => self.target().and_then(|target| name(db, target)),
        };
        Ok(Preview {
            reference,
            action: self.action(),
            impact,
            needs_confirmation,
            destination,
            name,
        })
    }

    fn select(
        &self,
        db: &Database,
        decision: Decision<'_>,
    ) -> Result<Option<GroupId>, CommandError> {
        if let Some(target) = self.chooser() {
            let selected = decision
                .destination
                .ok_or(CommandError::ChooseDestination)?;
            let id = group_id(db, selected).map_err(|_| CommandError::IllegalDestination)?;
            if !destination_is_legal(db, target, id) {
                return Err(CommandError::IllegalDestination);
            }
            if target.parent(db) == Some(id) {
                return Err(CommandError::NoChanges);
            }
            Ok(Some(id))
        } else if decision.destination.is_some() {
            Err(CommandError::UnexpectedDestination)
        } else {
            Ok(self.fixed_destination())
        }
    }
}

fn writable<'a>(state: &'a State, session: &str) -> Result<&'a Unlocked, CommandError> {
    let vault = unlocked(state, session).map_err(CommandError::Access)?;
    if let Some(reason) = write_restriction(state, vault) {
        return Err(CommandError::WriteRestricted(reason));
    }
    Ok(vault)
}

fn source_version(vault: &Unlocked) -> Result<[u8; 32], CommandError> {
    vault
        .draft_auth
        .as_ref()
        .map(|source| source.source_version())
        .ok_or(CommandError::WriteRestricted(
            WriteRestriction::SafePublicationUnavailable,
        ))
}

fn pending<'a>(
    state: &'a State,
    session: &str,
    reference: Token,
) -> Result<(&'a Database, &'a Pending), CommandError> {
    let vault = writable(state, session)?;
    let pending = vault
        .structure_command
        .as_ref()
        .filter(|pending| pending.reference == reference && pending.snapshot == vault.snapshot)
        .ok_or(CommandError::Expired)?;
    if pending.source_version != source_version(vault)? {
        return Err(CommandError::Expired);
    }
    Ok((&vault.database, pending))
}

impl Pending {
    fn checked_destination(
        &self,
        db: &Database,
        decision: Decision<'_>,
    ) -> Result<Option<GroupId>, CommandError> {
        if let Plan::Remove(plan) = &self.plan {
            let current = preview_removal(db, self.source_version, self.plan.target())
                .map_err(|_| CommandError::Expired)?;
            if current != *plan {
                return Err(CommandError::Expired);
            }
            if plan.needs_confirmation && !decision.confirmed {
                return Err(CommandError::ConfirmationRequired);
            }
        }
        self.plan.select(db, decision)
    }
}

pub(in crate::session) fn approve(
    state: &State,
    session: &str,
    reference: Token,
    decision: Decision<'_>,
) -> Result<Approved, CommandError> {
    let (db, witness) = pending(state, session, reference)?;
    Ok(Approved {
        reference,
        snapshot: witness.snapshot,
        destination: witness.checked_destination(db, decision)?,
        created_group: matches!(witness.plan, Plan::Create { .. }).then(GroupId::new),
        plan: witness.plan.clone(),
        source_version: witness.source_version,
    })
}

impl Core {
    pub fn preview_structure(
        &self,
        session: &str,
        intent: Intent<'_>,
    ) -> Result<Preview, CommandError> {
        self.with(|state| {
            // Even a rejected new selection supersedes the old menu.
            unlocked_mut(state, session)
                .map_err(CommandError::Access)?
                .structure_command = None;
            let reference = state.token();
            let vault = writable(state, session)?;
            let source_version = source_version(vault)?;
            let plan = Plan::new(vault, source_version, intent)?;
            let preview = plan.preview(&vault.database, reference)?;
            let pending = Pending {
                reference,
                snapshot: vault.snapshot,
                source_version,
                plan,
            };
            unlocked_mut(state, session)
                .map_err(CommandError::Access)?
                .structure_command = Some(pending);
            Ok(preview)
        })
    }

    /// Closing a menu or changing selection clears only the current workspace's preview.
    pub fn cancel_structure_preview(
        &self,
        session: &str,
        reference: Token,
    ) -> Result<(), CommandError> {
        self.with(|state| {
            let vault = unlocked_mut(state, session).map_err(CommandError::Access)?;
            if vault
                .structure_command
                .as_ref()
                .is_none_or(|pending| pending.reference != reference)
            {
                return Err(CommandError::Expired);
            }
            vault.structure_command = None;
            Ok(())
        })
    }

    pub fn structure_destinations(
        &self,
        session: &str,
        reference: Token,
        parent: Option<&str>,
    ) -> Result<DestinationPage, CommandError> {
        self.with(|state| {
            let (db, pending) = pending(state, session, reference)?;
            let target = pending
                .plan
                .chooser()
                .ok_or(CommandError::UnexpectedDestination)?;
            let parent = match parent {
                Some(id) => group_id(db, id).map_err(|_| CommandError::IllegalDestination)?,
                None if matches!(pending.plan, Plan::Move(_)) => {
                    target.parent(db).ok_or(CommandError::Missing)?
                }
                None => db.root().id(),
            };
            if !destination_is_legal(db, target, parent) {
                return Err(CommandError::IllegalDestination);
            }
            let group = db.group(parent).ok_or(CommandError::Missing)?;
            let children = group
                .group_ids()
                .filter(|id| destination_is_legal(db, target, *id))
                .map(|id| choice(db, id, Some(target)))
                .collect::<Result<Vec<_>, _>>()?;
            Ok(DestinationPage {
                parent: group.parent().map(|group| group.id().uuid().to_string()),
                current: choice(db, parent, Some(target))?,
                children,
            })
        })
    }

    #[cfg(test)]
    pub fn validate_structure_command(
        &self,
        session: &str,
        reference: Token,
        decision: Decision<'_>,
    ) -> Result<Validated, CommandError> {
        self.with(|state| {
            let (db, pending) = pending(state, session, reference)?;
            let selected = pending.checked_destination(db, decision)?;
            Ok(Validated {
                action: pending.plan.action(),
                destination: selected.map(|id| choice(db, id, None)).transpose()?,
            })
        })
    }
}

#[cfg(test)]
mod tests;
