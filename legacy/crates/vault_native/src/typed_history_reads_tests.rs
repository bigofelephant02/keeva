//! Real KDBX history indices and explicit disclosure; never Debug values.
use super::*;
struct Fixture {
    owner: u64,
    host: Arc<CoreHost>,
    token: SessionToken,
    id: String,
    empty: String,
    bytes: Vec<u8>,
}
impl Fixture {
    fn new() -> Self {
        Self::with_recycle_state(false)
    }

    fn with_recycle_state(recycled: bool) -> Self {
        Self::build(recycled, false, true)
    }

    fn build(recycled: bool, with_preview: bool, oversized_field: bool) -> Self {
        use keepass::db::Value;
        let mut db = keepass::db::Database::new();
        db.config.kdf_config = keepass::config::KdfConfig::Aes { rounds: 10 };
        db.meta.recyclebin_enabled = Some(true);
        let parent = if recycled {
            let bin = db.root_mut().add_group().id();
            db.meta.recyclebin_uuid = Some(bin.uuid());
            bin
        } else {
            db.root().id()
        };
        let id;
        {
            let mut group = db.group_mut(parent).unwrap();
            let mut entry = group.add_entry();
            id = entry.id().uuid().to_string();
            entry.add_attachment("empty.bin", Value::Unprotected(Vec::new()));
            entry.add_attachment("seven.bin", Value::Unprotected(vec![0; 7]));
            entry.add_attachment("protected.bin", Value::protected(vec![1, 0, 255]));
            for index in 0..3 {
                entry.set_unprotected("Title", format!("synthetic history {index}"));
                entry.set_protected("Password", format!("synthetic protected {index}"));
                entry.set_unprotected("Empty", "");
                // Existing XML<Key/> data remains readable; this does not
                // permit the editor to create an empty field name.
                entry.set_protected("", "synthetic unnamed historical value");
                entry.set_unprotected(
                    "Notes",
                    match index {
                        0 => "x".repeat(8192),
                        1 => "x".repeat(8193),
                        _ => "synthetic last".into(),
                    },
                );
                let snapshot = (*entry).clone();
                entry.history.get_or_insert_default().append_entry(snapshot);
            }
            entry.set_unprotected("Bounded", "x".repeat(8192));
            if oversized_field {
                entry.set_unprotected("Oversized", "x".repeat(8193));
            }
            if with_preview {
                let limit = vault_application::attachments::MAX_ATTACHMENT_TEXT_PREVIEW_BYTES;
                entry.add_attachment("bounded.txt", Value::Unprotected(vec![b'x'; limit]));
                entry.add_attachment("oversized.txt", Value::Unprotected(vec![b'x'; limit + 1]));
            }
        }
        let empty = db.root_mut().add_entry().id().uuid().to_string();
        let mut bytes = Vec::new();
        db.save(
            &mut bytes,
            keepass::DatabaseKey::new().with_password("fixture-only"),
        )
        .unwrap();
        let owner = crate::hosts().create().unwrap();
        let host = crate::hosts().get(owner).unwrap();
        #[cfg(feature = "local-product")]
        let codec = vault_kdbx::EditableKdbxCodec;
        #[cfg(not(feature = "local-product"))]
        let codec = vault_kdbx::KdbxCodec;
        let token = host.unlock(&codec, &bytes, "fixture-only").unwrap();
        Self {
            owner,
            host,
            token,
            id,
            empty,
            bytes,
        }
    }
    fn page(&self, offset: u64, limit: u32) -> Result<BridgeHistoryPage, BridgeReadError> {
        crate::api::query_entry_history_page(
            self.owner,
            self.token.handle,
            self.token.epoch,
            self.id.clone(),
            0,
            offset,
            limit,
        )
    }
    fn detail(&self, index: u64) -> Result<BridgeHistoryDetail, BridgeReadError> {
        crate::api::query_history_detail(
            self.owner,
            self.token.handle,
            self.token.epoch,
            self.id.clone(),
            index,
            0,
        )
    }
    fn field(&self, index: u64, name: &str) -> Result<BridgeHistoryField, BridgeReadError> {
        crate::api::query_history_field(
            self.owner,
            self.token.handle,
            self.token.epoch,
            self.id.clone(),
            index,
            0,
            name.into(),
        )
    }
    fn attachments(
        &self,
        offset: u64,
        limit: u32,
    ) -> Result<BridgeAttachmentPage, BridgeReadError> {
        crate::api::query_entry_attachments(
            self.owner,
            self.token.handle,
            self.token.epoch,
            self.id.clone(),
            0,
            offset,
            limit,
        )
    }
    fn read(&self, kind: u8) -> Result<(), BridgeReadError> {
        match kind {
            0 => self.page(0, 2).map(|_| ()),
            1 => self.detail(0).map(|_| ()),
            2 => self.field(0, "Password").map(|_| ()),
            3 => self.attachments(0, 2).map(|_| ()),
            _ => crate::api::query_entry_field(
                self.owner,
                self.token.handle,
                self.token.epoch,
                self.id.clone(),
                "Password".into(),
                0,
            )
            .map(|_| ()),
        }
    }
}
impl Drop for Fixture {
    fn drop(&mut self) {
        if let Ok(host) = crate::hosts().remove(self.owner) {
            host.shutdown();
        }
    }
}
#[test]
fn clear_confirmation_distinguishes_an_empty_bin_from_a_bin_with_an_empty_group() {
    use crate::api::{BridgeRecycleAction, BridgeRecyclePlanError};

    let _gate = crate::ABI_TEST_GATE
        .lock()
        .unwrap_or_else(|p| p.into_inner());
    for has_group in [false, true] {
        let mut db = keepass::db::Database::new();
        db.config.kdf_config = keepass::config::KdfConfig::Aes { rounds: 10 };
        let bin = db.root_mut().add_group().id();
        db.meta.recyclebin_uuid = Some(bin.uuid());
        db.meta.recyclebin_enabled = Some(true);
        if has_group {
            db.group_mut(bin).unwrap().add_group();
        }
        let mut bytes = Vec::new();
        db.save(
            &mut bytes,
            keepass::DatabaseKey::new().with_password("fixture-only"),
        )
        .unwrap();
        let owner = crate::hosts().create().unwrap();
        let host = crate::hosts().get(owner).unwrap();
        let token = host
            .unlock(&vault_kdbx::KdbxCodec, &bytes, "fixture-only")
            .unwrap();
        let result = futures::executor::block_on(crate::api::prepare_recycle_action(
            owner,
            token.handle,
            token.epoch,
            0,
            BridgeRecycleAction::Empty,
            None,
            false,
            false,
            |_| panic!("clearing the bin does not choose a destination"),
            || Box::pin(async { true }),
        ));
        if has_group {
            assert!(
                matches!(result, Ok(Some(plan)) if plan.confirm && plan.recycled_entry_count == Some(0))
            );
        } else {
            assert!(matches!(result, Err(BridgeRecyclePlanError::Unavailable)));
        }
        crate::destroy_host(owner).unwrap();
    }
}

#[test]
fn recycle_removal_plans_refuse_wrong_entry_state_before_confirmation() {
    use crate::api::{BridgeRecycleAction, BridgeRecyclePlanError, prepare_recycle_action};

    let _gate = crate::ABI_TEST_GATE
        .lock()
        .unwrap_or_else(|p| p.into_inner());
    for recycled in [false, true] {
        let f = Fixture::with_recycle_state(recycled);
        for action in [BridgeRecycleAction::Trash, BridgeRecycleAction::Delete] {
            let result = futures::executor::block_on(prepare_recycle_action(
                f.owner,
                f.token.handle,
                f.token.epoch,
                0,
                action,
                Some(f.id.clone()),
                false,
                false,
                |_| panic!("there is no restore destination"),
                || Box::pin(async { true }),
            ));
            if (action == BridgeRecycleAction::Delete) == recycled {
                assert!(matches!(result, Ok(Some(plan)) if plan.confirm == recycled));
            } else {
                assert!(matches!(result, Err(BridgeRecyclePlanError::Unavailable)));
            }
        }
    }
}

#[test]
fn recycle_planning_rejects_outdated_entry_and_group_projections() {
    use crate::api::{
        BridgeRecycleAction as Action, BridgeRecyclePlanError, prepare_recycle_action,
    };

    let _gate = crate::ABI_TEST_GATE
        .lock()
        .unwrap_or_else(|p| p.into_inner());
    let fixture = Fixture::with_recycle_state(true);
    for (action, id, group) in [
        (Action::Restore, Some(fixture.id.clone()), false),
        (Action::Delete, Some(fixture.id.clone()), false),
        (Action::Empty, None, true),
    ] {
        let result = futures::executor::block_on(prepare_recycle_action(
            fixture.owner,
            fixture.token.handle,
            fixture.token.epoch,
            1,
            action,
            id,
            group,
            false,
            |_| panic!("an outdated selection cannot ask for a destination"),
            || Box::pin(async { true }),
        ));
        assert!(matches!(result, Err(BridgeRecyclePlanError::Conflict)));
    }
    assert_eq!(fixture.host.session_revision(fixture.token).unwrap(), 0);
}

#[test]
fn unsafe_recycle_plans_cannot_request_a_writer() {
    use crate::api::{
        BridgeAttachmentRetirementScope, BridgeRecycleAction, BridgeRecycleActionPlan,
        BridgeSaveError, BridgeWorkspaceMutation, run_workspace_mutation,
    };

    let _gate = crate::ABI_TEST_GATE
        .lock()
        .unwrap_or_else(|p| p.into_inner());
    for recycled in [false, true] {
        let f = Fixture::with_recycle_state(recycled);
        let scope = BridgeAttachmentRetirementScope {
            host: f.owner,
            session: f.token.handle,
            epoch: f.token.epoch,
        };
        let result = futures::executor::block_on(run_workspace_mutation(
            scope,
            Some(0),
            BridgeWorkspaceMutation {
                entries: None,
                group: None,
                content: None,
                structural: None,
                credential: None,
                vault_settings: None,
                recycle: Some(BridgeRecycleActionPlan {
                    host: scope.host,
                    session: scope.session,
                    epoch: scope.epoch,
                    revision: 0,
                    action: if recycled {
                        BridgeRecycleAction::Restore
                    } else {
                        BridgeRecycleAction::Delete
                    },
                    confirm: !recycled,
                    bin_disabled: false,
                    id: Some(f.id.clone()),
                    group: false,
                    destination: None,
                    restore_root: false,
                    restore_path: None,
                    recycled_entry_count: None,
                }),
            },
            Some("synthetic-selection".into()),
            |_| panic!("an invalid recycle plan must not request a grant"),
            |_, _| panic!("no grant to adopt"),
            |_, _| panic!("no grant to close"),
            || panic!("an invalid recycle plan must not open a write scope"),
            || panic!("no save policy needed"),
            || panic!("no save scope to close"),
            || Box::pin(async { true }),
            || Box::pin(async { true }),
        ));
        assert!(matches!(
            result.save_error,
            Some(BridgeSaveError::InvalidArgument)
        ));
        assert!(result.accepted.is_none());
        if recycled {
            let plan = futures::executor::block_on(crate::api::prepare_recycle_action(
                scope.host,
                scope.session,
                scope.epoch,
                0,
                BridgeRecycleAction::Restore,
                Some(f.id.clone()),
                false,
                false,
                |_| {
                    Box::pin(async { Some(crate::api::BridgeRecycleRestoreChoice { group: None }) })
                },
                || Box::pin(async { true }),
            ))
            .ok()
            .flatten()
            .expect("the root was selected explicitly");
            assert!(plan.restore_root && plan.destination.is_some());
            assert!(crate::api::revalidate_recycle_plan(&plan).is_ok());
        }
    }
}

#[test]
fn invalid_group_and_entry_moves_are_refused_before_a_write_grant() {
    use crate::api::{
        BridgeAttachmentRetirementScope, BridgeEntryMutation, BridgeEntryMutationKind,
        BridgeGroupMutation, BridgeGroupMutationKind, BridgeSaveError, BridgeWorkspaceMutation,
        run_workspace_mutation,
    };

    let _gate = crate::ABI_TEST_GATE
        .lock()
        .unwrap_or_else(|p| p.into_inner());
    let mut db = keepass::db::Database::new();
    db.config.kdf_config = keepass::config::KdfConfig::Aes { rounds: 10 };
    let root = db.root().id();
    let group = db.root_mut().add_group().id();
    let (child, entry) = {
        let mut group = db.group_mut(group).unwrap();
        (group.add_group().id(), group.add_entry().id())
    };
    let bin = db.root_mut().add_group().id();
    db.meta.recyclebin_uuid = Some(bin.uuid());
    db.meta.recyclebin_enabled = Some(true);
    let mut bytes = Vec::new();
    db.save(
        &mut bytes,
        keepass::DatabaseKey::new().with_password("fixture-only"),
    )
    .unwrap();
    let owner = crate::hosts().create().unwrap();
    let host = crate::hosts().get(owner).unwrap();
    let token = host
        .unlock(&vault_kdbx::KdbxCodec, &bytes, "fixture-only")
        .unwrap();
    let scope = BridgeAttachmentRetirementScope {
        host: owner,
        session: token.handle,
        epoch: token.epoch,
    };

    for (source_group, destination, revision) in [
        (Some(group), child, None),
        (Some(group), root, None),
        (None, group, None),
        (None, bin, None),
        (Some(child), root, Some(1)),
    ] {
        let result = futures::executor::block_on(run_workspace_mutation(
            scope,
            revision,
            BridgeWorkspaceMutation {
                entries: source_group.is_none().then(|| {
                    vec![BridgeEntryMutation {
                        kind: BridgeEntryMutationKind::Move,
                        id: entry.uuid().to_string(),
                        target_group: Some(destination.uuid().to_string()),
                        tags: Vec::new(),
                    }]
                }),
                group: source_group.map(|source| BridgeGroupMutation {
                    kind: BridgeGroupMutationKind::Move,
                    id: Some(source.uuid().to_string()),
                    parent: Some(destination.uuid().to_string()),
                    name: None,
                }),
                content: None,
                recycle: None,
                structural: None,
                credential: None,
                vault_settings: None,
            },
            Some("synthetic-selection".into()),
            |_| panic!("invalid moves must not request a writer"),
            |_, _| panic!("no grant to adopt"),
            |_, _| panic!("no grant to close"),
            || panic!("invalid moves must not open a write scope"),
            || panic!("no save policy needed"),
            || panic!("no scope to close"),
            || Box::pin(async { true }),
            || Box::pin(async { true }),
        ));
        if revision.is_some() {
            assert_eq!(result.failure.as_deref(), Some("move_reselect"));
        } else {
            assert!(matches!(
                result.save_error,
                Some(BridgeSaveError::InvalidArgument)
            ));
        }
        assert!(result.accepted.is_none());
    }
    let valid_move = || {
        crate::mutation_flow::WorkspaceMutation::Group(BridgeGroupMutation {
            kind: BridgeGroupMutationKind::Move,
            id: Some(child.uuid().to_string()),
            parent: Some(root.uuid().to_string()),
            name: None,
        })
    };
    assert!(matches!(
        valid_move().prepare(scope, None),
        Ok((_, Some(0)))
    ));
    assert!(matches!(
        valid_move().prepare(scope, Some(1)),
        Err(crate::mutation_flow::SubmissionFailure::Scope(code)) if code == "move_reselect"
    ));
    let entry_move = || BridgeEntryMutation {
        id: entry.uuid().to_string(),
        kind: BridgeEntryMutationKind::Move,
        target_group: Some(root.uuid().to_string()),
        tags: Vec::new(),
    };
    let duplicates =
        crate::mutation_flow::WorkspaceMutation::Entries(vec![entry_move(), entry_move()]);
    assert!(matches!(
        duplicates.prepare(scope, None),
        Err(crate::mutation_flow::SubmissionFailure::Save(
            BridgeSaveError::InvalidArgument
        ))
    ));
    assert_eq!(host.session_revision(token).unwrap(), 0);
    crate::destroy_host(owner).unwrap();
}

#[test]
fn direct_removals_validate_before_authorization_and_capture_the_revision() {
    use crate::api::{
        BridgeAttachmentRetirementScope, BridgeEntryMutation, BridgeEntryMutationKind as EntryKind,
        BridgeGroupMutation, BridgeGroupMutationKind as GroupKind, BridgeSaveError,
        BridgeWorkspaceMutation, run_workspace_mutation,
    };
    use crate::mutation_flow::WorkspaceMutation;

    let _gate = crate::ABI_TEST_GATE
        .lock()
        .unwrap_or_else(|p| p.into_inner());
    let fixture = Fixture::new();
    let scope = BridgeAttachmentRetirementScope {
        host: fixture.owner,
        session: fixture.token.handle,
        epoch: fixture.token.epoch,
    };
    let entry = |kind, id: &str| BridgeEntryMutation {
        kind,
        id: id.into(),
        target_group: None,
        tags: Vec::new(),
    };
    let root = fixture
        .host
        .groups(fixture.token, 0, 1)
        .unwrap()
        .groups
        .remove(0);
    for is_group in [false, true] {
        let result = futures::executor::block_on(run_workspace_mutation(
            scope,
            None,
            BridgeWorkspaceMutation {
                entries: (!is_group).then(|| vec![entry(EntryKind::Delete, &fixture.id)]),
                group: is_group.then(|| BridgeGroupMutation {
                    kind: GroupKind::Delete,
                    id: Some(root.id.clone()),
                    parent: None,
                    name: None,
                }),
                content: None,
                recycle: None,
                structural: None,
                credential: None,
                vault_settings: None,
            },
            Some("synthetic-selection".into()),
            |_| panic!("invalid removal must not request a writer"),
            |_, _| panic!("no grant to adopt"),
            |_, _| panic!("no grant to close"),
            || panic!("invalid removal must not open a write scope"),
            || panic!("no save policy needed"),
            || panic!("no scope to close"),
            || Box::pin(async { true }),
            || Box::pin(async { true }),
        ));
        assert_eq!(result.save_error, Some(BridgeSaveError::InvalidArgument));
        assert!(result.accepted.is_none());
    }

    let batch = WorkspaceMutation::Entries(vec![
        entry(EntryKind::Trash, &fixture.id),
        entry(EntryKind::Trash, &fixture.empty),
    ]);
    assert!(batch.requires_clean());
    assert!(matches!(batch.prepare(scope, None), Ok((_, Some(0)))));
    assert_eq!(fixture.host.session_revision(fixture.token).unwrap(), 0);
}

#[test]
fn direct_restore_requires_a_valid_destination_before_writer_acquisition() {
    use crate::api::{
        BridgeAttachmentRetirementScope, BridgeEntryMutation, BridgeEntryMutationKind,
        BridgeSaveError, BridgeWorkspaceMutation, run_workspace_mutation,
    };
    use crate::mutation_flow::WorkspaceMutation;

    let _gate = crate::ABI_TEST_GATE
        .lock()
        .unwrap_or_else(|p| p.into_inner());
    let fixture = Fixture::with_recycle_state(true);
    let scope = BridgeAttachmentRetirementScope {
        host: fixture.owner,
        session: fixture.token.handle,
        epoch: fixture.token.epoch,
    };
    let restore = |destination| BridgeEntryMutation {
        kind: BridgeEntryMutationKind::Restore,
        id: fixture.id.clone(),
        target_group: destination,
        tags: Vec::new(),
    };
    let result = futures::executor::block_on(run_workspace_mutation(
        scope,
        None,
        BridgeWorkspaceMutation {
            entries: Some(vec![restore(None)]),
            group: None,
            content: None,
            recycle: None,
            structural: None,
            credential: None,
            vault_settings: None,
        },
        Some("synthetic-selection".into()),
        |_| panic!("restoring without a required destination must not request a writer"),
        |_, _| panic!("no grant to adopt"),
        |_, _| panic!("no grant to close"),
        || panic!("invalid restore must not open a write scope"),
        || panic!("no save policy needed"),
        || panic!("no scope to close"),
        || Box::pin(async { true }),
        || Box::pin(async { true }),
    ));
    assert_eq!(result.save_error, Some(BridgeSaveError::InvalidArgument));
    assert!(result.accepted.is_none());
    let root = fixture
        .host
        .groups(fixture.token, 0, 1)
        .unwrap()
        .groups
        .remove(0);
    let restore = WorkspaceMutation::Entries(vec![restore(Some(root.id))]);
    assert!(matches!(restore.prepare(scope, None), Ok((_, Some(0)))));
}

#[test]
fn tag_mutation_preflight_checks_the_entry_and_pins_its_revision() {
    use crate::api::{
        BridgeAttachmentRetirementScope, BridgeEntryMutation, BridgeEntryMutationKind,
        BridgeSaveError, BridgeWorkspaceMutation, run_workspace_mutation,
    };
    use crate::mutation_flow::{SubmissionFailure, WorkspaceMutation};

    let _gate = crate::ABI_TEST_GATE
        .lock()
        .unwrap_or_else(|p| p.into_inner());
    for recycled in [false, true] {
        let fixture = Fixture::with_recycle_state(recycled);
        let scope = BridgeAttachmentRetirementScope {
            host: fixture.owner,
            session: fixture.token.handle,
            epoch: fixture.token.epoch,
        };
        let edit = |tags| {
            WorkspaceMutation::Entries(vec![BridgeEntryMutation {
                id: fixture.id.clone(),
                kind: BridgeEntryMutationKind::AddTags,
                target_group: None,
                tags,
            }])
        };
        let prepared = edit(vec!["synthetic-tag".into()]).prepare(scope, None);
        if recycled {
            assert!(matches!(
                prepared,
                Err(SubmissionFailure::Save(BridgeSaveError::InvalidArgument))
            ));
        } else {
            assert!(matches!(prepared, Ok((_, Some(0)))));
        }
        assert!(matches!(
            edit(vec!["duplicate".into(); 2]).prepare(scope, Some(0)),
            Err(SubmissionFailure::Save(BridgeSaveError::InvalidArgument))
        ));
        if !recycled {
            let add_tags = |id, tags| BridgeEntryMutation {
                id,
                kind: BridgeEntryMutationKind::AddTags,
                target_group: None,
                tags,
            };
            let result = futures::executor::block_on(run_workspace_mutation(
                scope,
                Some(0),
                BridgeWorkspaceMutation {
                    entries: Some(vec![
                        add_tags(fixture.id.clone(), vec!["valid".into()]),
                        add_tags(fixture.empty.clone(), vec!["duplicate".into(); 2]),
                    ]),
                    group: None,
                    content: None,
                    recycle: None,
                    structural: None,
                    credential: None,
                    vault_settings: None,
                },
                Some("synthetic-selection".into()),
                |_| panic!("an invalid tag batch must not request a writer"),
                |_, _| panic!("no grant to adopt"),
                |_, _| panic!("no grant to close"),
                || panic!("an invalid tag batch must not open a write scope"),
                || panic!("no save policy needed"),
                || panic!("no scope to close"),
                || Box::pin(async { true }),
                || Box::pin(async { true }),
            ));
            assert!(matches!(
                result.save_error,
                Some(BridgeSaveError::InvalidArgument)
            ));
            assert!(result.accepted.is_none());
            let detail = fixture
                .host
                .entry_detail(fixture.token, &fixture.id)
                .unwrap();
            assert_eq!(detail.revision, 0);
            assert!(detail.tags.is_empty());
        }
    }
}

#[test]
fn malformed_draft_payload_is_rejected_before_borrowing_a_writer() {
    use crate::api::{
        BridgeDraftWorkspaceSubmission, BridgeEditingSessionIdentity, BridgeSaveError,
        run_draft_workspace_commit,
    };

    let _gate = crate::ABI_TEST_GATE
        .lock()
        .unwrap_or_else(|p| p.into_inner());
    let fixture = Fixture::new();
    for (tags, removed_attachments) in [
        (vec!["duplicate".to_owned(); 2], Vec::new()),
        (Vec::new(), vec!["empty.bin".to_owned(); 2]),
    ] {
        let result = futures::executor::block_on(run_draft_workspace_commit(
            BridgeEditingSessionIdentity {
                host: fixture.owner,
                session: fixture.token.handle,
                epoch: fixture.token.epoch,
            },
            0,
            BridgeDraftWorkspaceSubmission {
                id: Some(fixture.id.clone()),
                tags,
                removed_attachments,
                ..Default::default()
            },
            None,
            Some("synthetic-selection".into()),
            |_| panic!("an invalid draft must not request authorization"),
            |_, _| panic!("no grant to adopt"),
            |_, _| panic!("no grant to close"),
            || panic!("an invalid draft must not open a writer scope"),
            || panic!("no writer scope to close"),
            || Box::pin(async { true }),
        ));
        assert_eq!(result.save_error, Some(BridgeSaveError::InvalidArgument));
        assert!(!result.unchanged && result.receipt.is_none());
    }
    assert_eq!(fixture.host.session_revision(fixture.token).unwrap(), 0);
}

#[test]
fn draft_targets_are_checked_before_writer_acquisition() {
    use crate::api::{
        BridgeDraftMutationField, BridgeDraftWorkspaceSubmission, BridgeEditingSessionIdentity,
        BridgeSaveError, run_draft_workspace_commit,
    };

    let _gate = crate::ABI_TEST_GATE
        .lock()
        .unwrap_or_else(|p| p.into_inner());
    let fixture = Fixture::with_recycle_state(true);
    let groups = fixture.host.groups(fixture.token, 0, 2).unwrap().groups;
    let bin = groups
        .into_iter()
        .find(|group| group.recycle_bin)
        .unwrap()
        .id;
    let field = |name: &str, value: &str| BridgeDraftMutationField {
        name: name.into(),
        value: value.into(),
        original_name: None,
        protected: false,
        remove: false,
    };
    for (draft, error) in [
        (
            BridgeDraftWorkspaceSubmission {
                id: Some(fixture.id.clone()),
                tags: vec!["synthetic".into()],
                ..Default::default()
            },
            BridgeSaveError::InvalidArgument,
        ),
        (
            BridgeDraftWorkspaceSubmission {
                id: Some(fixture.empty.clone()),
                group: Some(bin),
                ..Default::default()
            },
            BridgeSaveError::InvalidArgument,
        ),
        (
            BridgeDraftWorkspaceSubmission {
                id: Some(fixture.empty.clone()),
                removed_attachments: vec!["missing.bin".into()],
                ..Default::default()
            },
            BridgeSaveError::NotFound,
        ),
        (
            BridgeDraftWorkspaceSubmission {
                group: Some("00000000-0000-0000-0000-000000000001".into()),
                fields: vec![field("Title", "Synthetic"), field("Keeplune.Type", "login")],
                ..Default::default()
            },
            BridgeSaveError::NotFound,
        ),
    ] {
        let result = futures::executor::block_on(run_draft_workspace_commit(
            BridgeEditingSessionIdentity {
                host: fixture.owner,
                session: fixture.token.handle,
                epoch: fixture.token.epoch,
            },
            0,
            draft,
            None,
            Some("synthetic-selection".into()),
            |_| panic!("an invalid draft target must not request authorization"),
            |_, _| panic!("no grant to adopt"),
            |_, _| panic!("no grant to close"),
            || panic!("an invalid draft target must not open a writer scope"),
            || panic!("no writer scope to close"),
            || Box::pin(async { true }),
        ));
        assert_eq!(result.save_error, Some(error));
        assert!(!result.unchanged && result.receipt.is_none());
    }
    assert_eq!(fixture.host.session_revision(fixture.token).unwrap(), 0);
}

#[test]
fn direct_attachment_removal_checks_the_name_and_revision_before_authorization() {
    use crate::api::{
        BridgeAttachmentRetirementScope, BridgeEntryContentMutation,
        BridgeEntryContentMutationKind, BridgeSaveError,
    };
    use crate::mutation_flow::{SubmissionFailure, WorkspaceMutation};

    let _gate = crate::ABI_TEST_GATE
        .lock()
        .unwrap_or_else(|p| p.into_inner());
    let fixture = Fixture::new();
    let scope = BridgeAttachmentRetirementScope {
        host: fixture.owner,
        session: fixture.token.handle,
        epoch: fixture.token.epoch,
    };
    let remove = |name: &str| {
        WorkspaceMutation::Content(BridgeEntryContentMutation {
            kind: BridgeEntryContentMutationKind::RemoveAttachment,
            id: fixture.id.clone(),
            index: None,
            name: Some(name.into()),
        })
    };
    assert!(matches!(
        remove("missing.bin").prepare(scope, None),
        Err(SubmissionFailure::Save(BridgeSaveError::NotFound))
    ));
    assert!(matches!(
        remove("empty.bin").prepare(scope, None),
        Ok((_, Some(0)))
    ));
    assert!(matches!(
        remove("empty.bin").prepare(scope, Some(1)),
        Err(SubmissionFailure::Save(BridgeSaveError::Conflict))
    ));
}

#[test]
fn draft_cannot_replace_an_occupied_field_by_adding_or_renaming() {
    use crate::api::{
        BridgeDraftMutationField, BridgeDraftWorkspaceSubmission, BridgeEditingSessionIdentity,
        run_draft_workspace_commit,
    };

    let _gate = crate::ABI_TEST_GATE
        .lock()
        .unwrap_or_else(|p| p.into_inner());
    let fixture = Fixture::new();
    for original_name in [None, Some("Notes".into())] {
        let result = futures::executor::block_on(run_draft_workspace_commit(
            BridgeEditingSessionIdentity {
                host: fixture.owner,
                session: fixture.token.handle,
                epoch: fixture.token.epoch,
            },
            0,
            BridgeDraftWorkspaceSubmission {
                id: Some(fixture.id.clone()),
                fields: vec![BridgeDraftMutationField {
                    original_name,
                    name: "Title".into(),
                    value: "Synthetic replacement".into(),
                    protected: false,
                    remove: false,
                }],
                ..Default::default()
            },
            None,
            Some("synthetic-selection".into()),
            |_| panic!("an occupied field name must not request authorization"),
            |_, _| panic!("no grant to adopt"),
            |_, _| panic!("no grant to close"),
            || panic!("an occupied field name must not open a writer scope"),
            || panic!("no writer scope to close"),
            || Box::pin(async { true }),
        ));
        assert_eq!(result.failure.as_deref(), Some("draft_field_exists"));
        assert!(result.receipt.is_none());
    }
    assert_eq!(fixture.host.session_revision(fixture.token).unwrap(), 0);
}

#[test]
fn group_name_edits_validate_target_and_revision_before_write_authority() {
    use crate::api::{
        BridgeAttachmentRetirementScope, BridgeGroupMutation, BridgeGroupMutationKind as Kind,
        BridgeSaveError as Error, BridgeWorkspaceMutation, run_workspace_mutation,
    };

    let _gate = crate::ABI_TEST_GATE
        .lock()
        .unwrap_or_else(|p| p.into_inner());
    let fixture = Fixture::with_recycle_state(true);
    let groups = fixture.host.groups(fixture.token, 0, 2).unwrap().groups;
    let bin = groups
        .iter()
        .find(|group| group.recycle_bin)
        .unwrap()
        .id
        .clone();
    let scope = BridgeAttachmentRetirementScope {
        host: fixture.owner,
        session: fixture.token.handle,
        epoch: fixture.token.epoch,
    };
    for (kind, target, name, revision) in [
        (Kind::Create, Some(bin.as_str()), "Synthetic", 0),
        (Kind::Rename, Some(bin.as_str()), "Synthetic", 0),
        (Kind::Create, None, "   ", 0),
        (Kind::Create, None, "Synthetic", 1),
    ] {
        let result = futures::executor::block_on(run_workspace_mutation(
            scope,
            Some(revision),
            BridgeWorkspaceMutation {
                group: Some(BridgeGroupMutation {
                    kind,
                    id: target.filter(|_| kind == Kind::Rename).map(str::to_owned),
                    parent: target.filter(|_| kind == Kind::Create).map(str::to_owned),
                    name: Some(name.into()),
                }),
                entries: None,
                content: None,
                recycle: None,
                structural: None,
                credential: None,
                vault_settings: None,
            },
            Some("synthetic-selection".into()),
            |_| panic!("invalid group edits must not request a writer"),
            |_, _| panic!("no grant to adopt"),
            |_, _| panic!("no grant to close"),
            || panic!("invalid group edits must not open a write scope"),
            || panic!("no save policy needed"),
            || panic!("no scope to close"),
            || Box::pin(async { true }),
            || Box::pin(async { true }),
        ));
        if revision == 0 {
            assert_eq!(result.save_error, Some(Error::InvalidArgument));
            assert!(result.failure.is_none());
        } else {
            assert!(result.save_error.is_none());
            assert_eq!(result.failure.as_deref(), Some("group_edit_reopen"));
        }
        assert!(result.accepted.is_none());
    }
    let create = crate::mutation_flow::WorkspaceMutation::Group(BridgeGroupMutation {
        kind: Kind::Create,
        id: None,
        parent: None,
        name: Some("Synthetic".into()),
    });
    assert!(matches!(create.prepare(scope, None), Ok((_, Some(0)))));
    assert_eq!(fixture.host.session_revision(fixture.token).unwrap(), 0);
}

#[test]
fn unavailable_history_targets_stop_before_saving_or_requesting_authority() {
    use crate::api::{BridgeHistoryMutationTarget, BridgeMutationCoordinator};

    let _gate = crate::ABI_TEST_GATE
        .lock()
        .unwrap_or_else(|p| p.into_inner());
    for recycled in [false, true] {
        let f = Fixture::with_recycle_state(recycled);
        let detail =
            crate::api::query_entry_detail(f.owner, f.token.handle, f.token.epoch, f.id.clone())
                .unwrap();
        assert_eq!(detail.content_mutation_allowed, !recycled);
        let total = f.page(0, 1).unwrap().total;
        let (index, expected) = if recycled {
            assert!(f.detail(0).is_ok());
            (0, BridgeReadError::InvalidArgument)
        } else {
            (total, BridgeReadError::NotFound)
        };
        for deleting in [false, true] {
            let coordinator = BridgeMutationCoordinator::new();
            let outcome = futures::executor::block_on(coordinator.run_history(
                BridgeHistoryMutationTarget {
                    host: f.owner,
                    session: f.token.handle,
                    epoch: f.token.epoch,
                    entry_id: f.id.clone(),
                    revision: 0,
                    index,
                    deleting,
                },
                Some("synthetic-selection".into()),
                |_| panic!("an unavailable history target must not request an editing grant"),
                |_, _| panic!("no grant to adopt"),
                |_, _| panic!("no grant to withdraw"),
                || panic!("an unavailable history target must not open a save scope"),
                || panic!("no save settings needed"),
                || panic!("no save scope to close"),
                |_| panic!("an unavailable history target must not attempt a save"),
                |_| panic!("no mutation was accepted"),
                |_| panic!("no write state needed for a missing target"),
                || Box::pin(async { true }),
            ));
            assert!(matches!(outcome, Err(error) if error == expected));
            assert_eq!(f.page(0, 1).unwrap().total, total);
        }
    }
}

#[test]
fn recycled_attachment_target_stops_before_borrowing_or_opening_a_write_scope() {
    use crate::api::{
        BridgeAttachmentRetirementScope, BridgeEditingSessionIdentity, BridgeWorkspaceGrantError,
        add_staged_entry_attachment, run_attachment_change,
    };

    let _gate = crate::ABI_TEST_GATE
        .lock()
        .unwrap_or_else(|p| p.into_inner());
    let f = Fixture::with_recycle_state(true);
    let result = futures::executor::block_on(run_attachment_change(
        BridgeEditingSessionIdentity {
            host: f.owner,
            session: f.token.handle,
            epoch: f.token.epoch,
        },
        f.id.clone(),
        0,
        Some("synthetic-selection".into()),
        |_| panic!("the target must be checked before observing write state"),
        |_| panic!("a recycled entry must not initiate a save"),
        |_| panic!("a recycled entry must not request an editing grant"),
        |_, _| panic!("no grant to adopt"),
        |_, _| panic!("no grant to close"),
        || panic!("a recycled entry must not dispatch an attachment change"),
        || Box::pin(async { true }),
    ));
    assert!(matches!(result, Err(BridgeWorkspaceGrantError::Conflict)));

    let result = futures::executor::block_on(add_staged_entry_attachment(
        BridgeAttachmentRetirementScope {
            host: f.owner,
            session: f.token.handle,
            epoch: f.token.epoch,
        },
        f.id.clone(),
        0,
        || panic!("direct intake must check the target before opening a scope"),
        || panic!("no attachment picker may open"),
        || panic!("no scope to close"),
        |_| panic!("no attachment was accepted"),
        |_| panic!("nothing to save"),
        |_| panic!("nothing to retry"),
        || Box::pin(async { true }),
    ));
    assert!(!result.changed);
    assert_eq!(result.failure.as_deref(), Some("core_10"));
}

#[test]
fn attachment_intake_suppresses_late_scope_and_picker_failures() {
    use crate::api::{
        BridgeAttachmentPickReply, BridgeAttachmentRetirementScope, BridgeSafeSaveRequest,
        BridgeSaveScopeReply, add_staged_entry_attachment,
    };
    use std::sync::atomic::{AtomicBool, Ordering};

    let _gate = crate::ABI_TEST_GATE
        .lock()
        .unwrap_or_else(|p| p.into_inner());
    let f = Fixture::new();
    let scope = BridgeAttachmentRetirementScope {
        host: f.owner,
        session: f.token.handle,
        epoch: f.token.epoch,
    };
    for expire_at_open in [true, false] {
        let current = Arc::new(AtomicBool::new(true));
        let closed = Arc::new(AtomicBool::new(false));
        let reply = futures::executor::block_on(add_staged_entry_attachment(
            scope,
            f.id.clone(),
            0,
            || {
                let reply = if expire_at_open {
                    current.store(false, Ordering::SeqCst);
                    BridgeSaveScopeReply {
                        request: None,
                        failure: Some("late_open".into()),
                    }
                } else {
                    BridgeSaveScopeReply {
                        request: Some(BridgeSafeSaveRequest {
                            host_handle: scope.host,
                            session_handle: scope.session,
                            epoch: scope.epoch,
                            writer: 1,
                            registration: 1,
                        }),
                        failure: None,
                    }
                };
                Box::pin(async move { reply })
            },
            {
                let current = current.clone();
                move || {
                    assert!(!expire_at_open);
                    current.store(false, Ordering::SeqCst);
                    Box::pin(async {
                        BridgeAttachmentPickReply {
                            item: None,
                            failure: Some("late_pick".into()),
                        }
                    })
                }
            },
            {
                let closed = closed.clone();
                move || {
                    assert!(!closed.swap(true, Ordering::SeqCst));
                    Box::pin(async { true })
                }
            },
            |_| panic!("no attachment was accepted"),
            |_| panic!("nothing to save"),
            |_| panic!("nothing to retry"),
            || {
                let current = current.load(Ordering::SeqCst);
                Box::pin(async move { current })
            },
        ));
        assert!(!reply.changed);
        assert!(reply.failure.is_none());
        assert!(closed.load(Ordering::SeqCst));
    }
}

#[test]
fn typed_history_real_cipher_pages_keep_original_indices_metadata_and_explicit_field_limits() {
    let _gate = crate::ABI_TEST_GATE
        .lock()
        .unwrap_or_else(|p| p.into_inner());
    let f = Fixture::new();
    let first = f.page(0, 2).unwrap();
    assert_eq!(first.total, 3);
    assert_eq!(first.offset, 0);
    assert_eq!(first.revision, 0);
    assert_eq!(
        first.history.iter().map(|h| h.index).collect::<Vec<_>>(),
        vec![2, 1]
    );
    assert!(
        first
            .history
            .iter()
            .all(|h| h.attachments == 3 && h.fields >= 4)
    );
    let last = f.page(2, 2).unwrap();
    assert_eq!(last.history.len(), 1);
    assert_eq!(last.history[0].index, 0);
    assert!(f.page(u64::MAX, 100).unwrap().history.is_empty());
    let detail = f.detail(0).unwrap();
    assert_eq!(detail.index, 0);
    assert!(
        detail
            .fields
            .iter()
            .any(|field| field.name == "Password" && field.protected && !field.empty)
    );
    assert!(
        detail
            .fields
            .iter()
            .any(|field| field.name == "Empty" && !field.protected && field.empty)
    );
    assert!(
        detail
            .fields
            .iter()
            .any(|field| field.name.is_empty() && field.protected && !field.empty)
    );
    let unnamed = f.field(0, "").unwrap();
    assert!(
        unnamed.value == "synthetic unnamed historical value",
        "existing unnamed history field became unreadable"
    );
    assert!(matches!(
        f.field(0, "\0"),
        Err(BridgeReadError::InvalidArgument)
    ));
    assert!(matches!(
        f.field(0, &"x".repeat(4097)),
        Err(BridgeReadError::InvalidArgument)
    ));
    let protected = f.field(0, "Password").unwrap();
    assert!(
        protected.value == "synthetic protected 0",
        "historical field index changed"
    );
    assert_eq!(f.field(0, "Notes").unwrap().value.len(), 8192);
    assert!(matches!(
        f.field(1, "Notes"),
        Err(BridgeReadError::ResourceLimit)
    ));
    assert!(matches!(f.detail(3), Err(BridgeReadError::NotFound)));
    assert!(matches!(
        f.field(0, "Missing"),
        Err(BridgeReadError::NotFound)
    ));
    assert!(matches!(
        f.page(0, 0),
        Err(BridgeReadError::InvalidArgument)
    ));
    assert!(matches!(
        f.page(0, 101),
        Err(BridgeReadError::InvalidArgument)
    ));
    assert!(matches!(
        crate::api::query_entry_history_page(
            f.owner,
            f.token.handle,
            f.token.epoch,
            "missing".into(),
            0,
            0,
            10
        ),
        Err(BridgeReadError::InvalidArgument)
    ));
    assert!(matches!(
        crate::api::query_entry_history_page(
            f.owner,
            f.token.handle,
            f.token.epoch,
            "00000000-0000-0000-0000-000000000000".into(),
            0,
            0,
            10
        ),
        Err(BridgeReadError::NotFound)
    ));
    let empty = crate::api::query_entry_history_page(
        f.owner,
        f.token.handle,
        f.token.epoch,
        f.empty.clone(),
        0,
        0,
        10,
    )
    .unwrap();
    assert_eq!(empty.total, 0);
    assert!(empty.history.is_empty());
    assert!(!f.bytes.is_empty());
}
#[test]
fn typed_attachment_metadata_counts_bytes_and_pages_without_disclosing_payload() {
    let _gate = crate::ABI_TEST_GATE
        .lock()
        .unwrap_or_else(|p| p.into_inner());
    let f = Fixture::new();
    let first = f.attachments(0, 2).unwrap();
    assert_eq!(first.total, 3);
    assert_eq!(first.offset, 0);
    assert_eq!(first.attachments.len(), 2);
    assert!(
        first
            .attachments
            .iter()
            .any(|a| a.name == "empty.bin" && a.bytes == 0)
    );
    assert!(
        first
            .attachments
            .iter()
            .any(|a| a.name == "protected.bin" && a.bytes == 3)
    );
    let last = f.attachments(2, 2).unwrap();
    assert_eq!(last.attachments.len(), 1);
    assert!(last.attachments[0].name == "seven.bin");
    assert_eq!(last.attachments[0].bytes, 7);
    assert!(f.attachments(u64::MAX, 100).unwrap().attachments.is_empty());
    assert!(matches!(
        f.attachments(0, 101),
        Err(BridgeReadError::InvalidArgument)
    ));
    assert!(matches!(
        f.attachments(0, 0),
        Err(BridgeReadError::InvalidArgument)
    ));
    let empty = crate::api::query_entry_attachments(
        f.owner,
        f.token.handle,
        f.token.epoch,
        f.empty.clone(),
        0,
        0,
        10,
    )
    .unwrap();
    assert_eq!(empty.total, 0);
}
#[test]
fn attachment_text_preview_enforces_the_byte_limit_and_rejects_late_lock() {
    let _gate = crate::ABI_TEST_GATE
        .lock()
        .unwrap_or_else(|p| p.into_inner());
    let f = Fixture::build(false, true, true);
    let preview =
        |name| attachment_text_preview(f.owner, f.token.handle, f.token.epoch, &f.id, 0, name);
    assert_eq!(
        preview("bounded.txt").unwrap().text.len(),
        vault_application::attachments::MAX_ATTACHMENT_TEXT_PREVIEW_BYTES,
    );
    assert!(matches!(
        preview("oversized.txt"),
        Err(BridgeReadError::ResourceLimit)
    ));
    let host = f.host.clone();
    let session = f.token.handle;
    AFTER_QUERY.with(|hook| {
        *hook.borrow_mut() = Some(Box::new(move || {
            host.lock(session).unwrap();
        }));
    });
    assert!(matches!(
        preview("oversized.txt"),
        Err(BridgeReadError::StaleEpoch)
    ));
}

#[test]
fn typed_history_and_attachment_reads_reject_late_lifecycle_results_for_every_projection() {
    let _gate = crate::ABI_TEST_GATE
        .lock()
        .unwrap_or_else(|p| p.into_inner());
    for kind in 0..5 {
        for action in ["lock", "close", "shutdown", "remove"] {
            let f = Fixture::new();
            let host = f.host.clone();
            let session = f.token.handle;
            let owner = f.owner;
            AFTER_QUERY.with(|hook| {
                *hook.borrow_mut() = Some(Box::new(move || match action {
                    "lock" => {
                        host.lock(session).unwrap();
                    }
                    "close" => {
                        host.close(session).unwrap();
                    }
                    "shutdown" => host.shutdown(),
                    "remove" => {
                        crate::hosts().remove(owner).unwrap().shutdown();
                    }
                    _ => unreachable!(),
                }))
            });
            assert!(
                f.read(kind).is_err(),
                "late historical/attachment projection escaped revocation"
            );
        }
    }
}
#[cfg(feature = "local-product")]
#[test]
fn typed_history_and_attachment_pagination_reject_actual_revision_changes() {
    use vault_application::storage::{EncryptedSnapshot, StorageVersion};
    let _gate = crate::ABI_TEST_GATE
        .lock()
        .unwrap_or_else(|p| p.into_inner());
    for kind in 0..5 {
        let f = Fixture::new();
        let binding = f
            .host
            .save_attach(
                f.token,
                &EncryptedSnapshot {
                    bytes: f.bytes.clone(),
                    version: StorageVersion(1),
                },
            )
            .unwrap();
        let host = f.host.clone();
        let token = f.token;
        let entry = f.id.clone();
        AFTER_QUERY.with(|hook| {
            *hook.borrow_mut() = Some(Box::new(move || {
                host.edit_title(token, binding, &entry, "synthetic candidate")
                    .unwrap()
            }))
        });
        assert!(matches!(f.read(kind), Err(BridgeReadError::Conflict)));
        assert!(matches!(f.page(1, 2), Err(BridgeReadError::Conflict)));
        assert!(matches!(
            f.attachments(1, 2),
            Err(BridgeReadError::Conflict)
        ));
    }
}

#[test]
fn typed_current_entry_field_preserves_empty_key_and_exact_bounded_explicit_disclosure() {
    let _gate = crate::ABI_TEST_GATE
        .lock()
        .unwrap_or_else(|p| p.into_inner());
    let f = Fixture::new();
    let read = |name: &str, revision: u64| {
        crate::api::query_entry_field(
            f.owner,
            f.token.handle,
            f.token.epoch,
            f.id.clone(),
            name.into(),
            revision,
        )
    };
    let value = read("Password", 0).unwrap();
    assert_eq!(value.epoch, f.token.epoch);
    assert_eq!(value.revision, 0);
    assert!(
        value.value == "synthetic protected 2",
        "explicit current field selected another version"
    );
    assert!(
        read("", 0).unwrap().value == "synthetic unnamed historical value",
        "existing empty field name became unreadable"
    );
    assert_eq!(read("Bounded", 0).unwrap().value.len(), 8192);
    assert!(matches!(
        read("Oversized", 0),
        Err(BridgeReadError::ResourceLimit)
    ));
    assert!(matches!(
        read("Password", 1),
        Err(BridgeReadError::Conflict)
    ));
    assert!(matches!(read("Missing", 0), Err(BridgeReadError::NotFound)));
    assert!(matches!(
        read("\0", 0),
        Err(BridgeReadError::InvalidArgument)
    ));
    assert!(matches!(
        read(&"x".repeat(4097), 0),
        Err(BridgeReadError::InvalidArgument)
    ));
    let other = Fixture::new();
    assert!(
        crate::api::query_entry_field(
            other.owner,
            f.token.handle,
            f.token.epoch,
            f.id.clone(),
            "Password".into(),
            0
        )
        .is_err()
    );
    let mut zeroized = read("Password", 0).unwrap();
    zeroize::Zeroize::zeroize(&mut zeroized);
    assert!(zeroized.value.is_empty());

    let host = f.host.clone();
    let token = f.token;
    AFTER_QUERY.with(|hook| {
        *hook.borrow_mut() = Some(Box::new(move || {
            host.lock(token.handle).unwrap();
        }));
    });
    assert!(matches!(
        read("Oversized", 0),
        Err(BridgeReadError::Locked | BridgeReadError::StaleEpoch)
    ));
}

#[test]
fn entry_draft_withholds_the_whole_snapshot_on_failure_or_lock() {
    let _gate = crate::ABI_TEST_GATE
        .lock()
        .unwrap_or_else(|p| p.into_inner());
    let oversized = Fixture::new();
    let draft =
        |f: &Fixture| query_entry_draft(f.owner, f.token.handle, f.token.epoch, f.id.clone(), 0);
    assert!(matches!(
        draft(&oversized),
        Err(BridgeReadError::ResourceLimit)
    ));
    let recycled = Fixture::build(true, false, false);
    assert!(matches!(
        draft(&recycled),
        Err(BridgeReadError::InvalidArgument)
    ));
    let detail = query_entry_detail(
        recycled.owner,
        recycled.token.handle,
        recycled.token.epoch,
        recycled.id.clone(),
    )
    .unwrap();
    assert!(!detail.content_mutation_allowed);

    let f = Fixture::build(false, false, false);
    let snapshot = draft(&f).unwrap();
    let page = snapshot.attachments;
    assert_eq!(
        (page.epoch, page.revision, page.total),
        (f.token.epoch, 0, 3)
    );
    assert_eq!(page.attachments.len(), 3);
    assert!(snapshot.fields.iter().any(|field| {
        field.name == "Password" && field.protected && field.value == "synthetic protected 2"
    }));
    assert!(snapshot.fields.iter().any(|field| field.name.is_empty()));

    let host = f.host.clone();
    let token = f.token;
    AFTER_QUERY.with(|hook| {
        *hook.borrow_mut() = Some(Box::new(move || {
            host.lock(token.handle).unwrap();
        }));
    });
    assert!(matches!(
        draft(&f),
        Err(BridgeReadError::Locked | BridgeReadError::StaleEpoch)
    ));
}

#[test]
fn workspace_field_copy_fences_current_and_historical_values() {
    use BridgeClipboardCopyOutcome::*;
    use futures::executor::block_on;
    let _gate = crate::ABI_TEST_GATE
        .lock()
        .unwrap_or_else(|p| p.into_inner());
    for index in [None, Some(0)] {
        let f = Fixture::new();
        let session = || BridgeEditingSessionIdentity {
            host: f.owner,
            session: f.token.handle,
            epoch: f.token.epoch,
        };
        let expected = if index.is_some() {
            "synthetic protected 0"
        } else {
            "synthetic protected 2"
        };
        let checks = std::cell::Cell::new(0);
        let cancelled = block_on(crate::api::copy_workspace_field(
            session(),
            f.id.clone(),
            "Password".into(),
            index,
            0,
            || {
                checks.set(checks.get() + 1);
                Box::pin(std::future::ready(checks.get() == 1))
            },
            |_| panic!("a deselected field must not reach the clipboard"),
        ));
        assert!(matches!(cancelled, Ok(Revoked)));

        for accepted in [false, true] {
            let result = block_on(crate::api::copy_workspace_field(
                session(),
                f.id.clone(),
                "Password".into(),
                index,
                0,
                || Box::pin(std::future::ready(true)),
                |value| {
                    assert!(value == expected);
                    Box::pin(std::future::ready(accepted))
                },
            ));
            assert!(if accepted {
                matches!(result, Ok(Copied))
            } else {
                matches!(result, Ok(Unavailable))
            });
        }
        let late = block_on(crate::api::copy_workspace_field(
            session(),
            f.id.clone(),
            "Password".into(),
            index,
            0,
            || Box::pin(std::future::ready(true)),
            |_| {
                f.host.lock(f.token.handle).unwrap();
                Box::pin(std::future::ready(true))
            },
        ));
        assert!(matches!(
            late,
            Err(BridgeReadError::StaleEpoch | BridgeReadError::Locked)
        ));
    }
}
