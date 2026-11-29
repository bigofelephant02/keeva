//! Bridge projections for structural command previews and validation.
use keelune_core::{structure, workspace::WriteRestriction};

use super::{
    session::{OpenErrorView, core},
    workspace::WriteRestrictionView,
};

#[derive(Clone, Copy)]
pub enum StructureObjectKindView {
    Entry,
    Group,
}

pub struct StructureObjectView {
    pub kind: StructureObjectKindView,
    pub id: String,
}

impl<'a> From<&'a StructureObjectView> for structure::ObjectRef<'a> {
    fn from(value: &'a StructureObjectView) -> Self {
        match value.kind {
            StructureObjectKindView::Entry => Self::Entry(&value.id),
            StructureObjectKindView::Group => Self::Group(&value.id),
        }
    }
}

#[derive(Clone, Copy)]
pub enum StructureIntentKindView {
    CreateGroup,
    RenameGroup,
    Move,
    Remove,
    Restore,
    EmptyRecycle,
}

pub struct StructureIntentView {
    pub kind: StructureIntentKindView,
    pub object: Option<StructureObjectView>,
    pub group: Option<String>,
    pub name: Option<String>,
}

impl<'a> TryFrom<&'a StructureIntentView> for structure::Intent<'a> {
    type Error = StructureIssueView;

    fn try_from(value: &'a StructureIntentView) -> Result<Self, Self::Error> {
        use StructureIntentKindView as Kind;
        Ok(
            match (
                value.kind,
                value.object.as_ref(),
                value.group.as_deref(),
                value.name.as_deref(),
            ) {
                (Kind::CreateGroup, None, Some(parent), Some(name)) => {
                    Self::CreateGroup { parent, name }
                }
                (Kind::RenameGroup, None, Some(group), Some(name)) => {
                    Self::RenameGroup { group, name }
                }
                (Kind::Move, Some(object), None, None) => Self::Move(object.into()),
                (Kind::Remove, Some(object), None, None) => Self::Remove(object.into()),
                (Kind::Restore, Some(object), None, None) => Self::Restore(object.into()),
                (Kind::EmptyRecycle, None, None, None) => Self::EmptyRecycle,
                _ => return Err(StructureIssueKindView::InvalidIntent.into()),
            },
        )
    }
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum StructureActionView {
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

impl From<structure::Action> for StructureActionView {
    fn from(value: structure::Action) -> Self {
        use structure::Action;
        match value {
            Action::CreateGroup => Self::CreateGroup,
            Action::RenameGroup => Self::RenameGroup,
            Action::Move => Self::Move,
            Action::Trash => Self::Trash,
            Action::DeletePermanently => Self::DeletePermanently,
            Action::Restore => Self::Restore,
            Action::EmptyRecycle => Self::EmptyRecycle,
            Action::Undo => Self::Undo,
            Action::Redo => Self::Redo,
        }
    }
}

pub struct StructureImpactView {
    pub entries: u64,
    pub groups: u64,
}

#[derive(Clone, Copy)]
pub enum StructureDestinationKindView {
    None,
    Fixed,
    Choose,
}

pub struct StructureDestinationChoiceView {
    pub id: String,
    pub name: String,
    pub is_root: bool,
    pub can_select: bool,
    pub has_children: bool,
}

impl From<structure::DestinationChoice> for StructureDestinationChoiceView {
    fn from(value: structure::DestinationChoice) -> Self {
        Self {
            id: value.id,
            name: value.name,
            is_root: value.is_root,
            can_select: value.can_select,
            has_children: value.has_children,
        }
    }
}

pub struct StructureDestinationPageView {
    pub parent: Option<String>,
    pub current: StructureDestinationChoiceView,
    pub children: Vec<StructureDestinationChoiceView>,
}

impl From<structure::DestinationPage> for StructureDestinationPageView {
    fn from(value: structure::DestinationPage) -> Self {
        Self {
            parent: value.parent,
            current: value.current.into(),
            children: value.children.into_iter().map(Into::into).collect(),
        }
    }
}

pub struct StructurePreviewView {
    pub reference: u64,
    pub action: StructureActionView,
    pub impact: Option<StructureImpactView>,
    pub needs_confirmation: bool,
    pub destination: StructureDestinationKindView,
    pub fixed_destination: Option<StructureDestinationChoiceView>,
    pub name: Option<String>,
}

impl From<structure::Preview> for StructurePreviewView {
    fn from(value: structure::Preview) -> Self {
        use StructureDestinationKindView as Kind;
        use structure::Destination;
        let (destination, fixed_destination) = match value.destination {
            Destination::None => (Kind::None, None),
            Destination::Choose => (Kind::Choose, None),
            Destination::Fixed(choice) => (Kind::Fixed, Some(choice.into())),
        };
        Self {
            reference: value.reference,
            action: value.action.into(),
            impact: value.impact.map(|impact| StructureImpactView {
                entries: impact.entries as u64,
                groups: impact.groups as u64,
            }),
            needs_confirmation: value.needs_confirmation,
            destination,
            fixed_destination,
            name: value.name,
        }
    }
}

pub struct StructureDecisionView {
    pub confirmed: bool,
    pub destination: Option<String>,
}

#[derive(Clone, Copy)]
pub enum StructureUndoDirectionView {
    Undo,
    Redo,
}

impl From<StructureUndoDirectionView> for structure::Direction {
    fn from(value: StructureUndoDirectionView) -> Self {
        match value {
            StructureUndoDirectionView::Undo => Self::Undo,
            StructureUndoDirectionView::Redo => Self::Redo,
        }
    }
}

pub struct StructureUndoStateView {
    pub reference: u64,
    pub can_undo: bool,
    pub can_redo: bool,
}

#[flutter_rust_bridge::frb(sync)]
pub fn workspace_structure_undo_state(
    session: String,
) -> Result<StructureUndoStateView, super::workspace_save::DraftSaveIssueView> {
    let state = core().structure_undo_state(&session)?;
    Ok(StructureUndoStateView {
        reference: state.reference,
        can_undo: state.can_undo,
        can_redo: state.can_redo,
    })
}

pub struct StructureValidatedView {
    pub action: StructureActionView,
    pub destination: Option<StructureDestinationChoiceView>,
}

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum StructureIssueKindView {
    Access,
    WriteRestricted,
    InvalidIntent,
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

pub struct StructureIssueView {
    pub kind: StructureIssueKindView,
    pub access: Option<OpenErrorView>,
    pub write_restriction: Option<WriteRestrictionView>,
}

impl From<StructureIssueKindView> for StructureIssueView {
    fn from(kind: StructureIssueKindView) -> Self {
        Self {
            kind,
            access: None,
            write_restriction: None,
        }
    }
}

impl From<structure::CommandError> for StructureIssueView {
    fn from(value: structure::CommandError) -> Self {
        use StructureIssueKindView as Kind;
        use structure::CommandError as Error;
        let kind = match value {
            Error::Access(error) => {
                return Self {
                    access: Some(error.into()),
                    ..Kind::Access.into()
                };
            }
            Error::WriteRestricted(reason) => {
                let view = match reason {
                    WriteRestriction::FilePermission => WriteRestrictionView::FilePermission,
                    WriteRestriction::SafePublicationUnavailable => {
                        WriteRestrictionView::SafePublicationUnavailable
                    }
                };
                return Self {
                    write_restriction: Some(view),
                    ..Kind::WriteRestricted.into()
                };
            }
            Error::Expired => Kind::Expired,
            Error::Missing => Kind::Missing,
            Error::IllegalDestination => Kind::IllegalDestination,
            Error::ProtectedGroup => Kind::ProtectedGroup,
            Error::Recycled => Kind::Recycled,
            Error::NotRecycled => Kind::NotRecycled,
            Error::UnexpectedDestination => Kind::UnexpectedDestination,
            Error::ChooseDestination => Kind::ChooseDestination,
            Error::InvalidName => Kind::InvalidName,
            Error::ConfirmationRequired => Kind::ConfirmationRequired,
            Error::NoChanges => Kind::NoChanges,
            Error::Empty => Kind::Empty,
            Error::Limit => Kind::Limit,
        };
        kind.into()
    }
}

#[flutter_rust_bridge::frb(sync)]
pub fn workspace_preview_structure(
    session: String,
    intent: StructureIntentView,
) -> Result<StructurePreviewView, StructureIssueView> {
    Ok(core()
        .preview_structure(&session, (&intent).try_into()?)?
        .into())
}

#[flutter_rust_bridge::frb(sync)]
pub fn workspace_structure_destinations(
    session: String,
    reference: u64,
    parent: Option<String>,
) -> Result<StructureDestinationPageView, StructureIssueView> {
    Ok(core()
        .structure_destinations(&session, reference, parent.as_deref())?
        .into())
}

#[flutter_rust_bridge::frb(sync)]
pub fn workspace_validate_structure(
    session: String,
    reference: u64,
    decision: StructureDecisionView,
) -> Result<StructureValidatedView, StructureIssueView> {
    let validated = core().validate_structure_command(
        &session,
        reference,
        structure::Decision {
            confirmed: decision.confirmed,
            destination: decision.destination.as_deref(),
        },
    )?;
    Ok(StructureValidatedView {
        action: validated.action.into(),
        destination: validated.destination.map(Into::into),
    })
}

#[flutter_rust_bridge::frb(sync)]
pub fn workspace_cancel_structure_preview(
    session: String,
    reference: u64,
) -> Result<(), StructureIssueView> {
    Ok(core().cancel_structure_preview(&session, reference)?)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn only_shape_valid_intents_cross_the_bridge() {
        let mut input = StructureIntentView {
            kind: StructureIntentKindView::RenameGroup,
            object: None,
            group: Some("synthetic target".to_owned()),
            name: Some("synthetic name".to_owned()),
        };
        assert!(matches!(
            structure::Intent::try_from(&input),
            Ok(structure::Intent::RenameGroup {
                group: "synthetic target",
                name: "synthetic name"
            })
        ));
        input.kind = StructureIntentKindView::EmptyRecycle;
        assert!(
            structure::Intent::try_from(&input)
                .is_err_and(|issue| issue.kind == StructureIssueKindView::InvalidIntent)
        );
    }

    #[test]
    fn write_restrictions_keep_the_same_type_as_workspace_start() {
        let issue = StructureIssueView::from(structure::CommandError::WriteRestricted(
            WriteRestriction::SafePublicationUnavailable,
        ));
        assert!(issue.kind == StructureIssueKindView::WriteRestricted);
        assert!(matches!(
            issue.write_restriction,
            Some(WriteRestrictionView::SafePublicationUnavailable)
        ));
    }
}
