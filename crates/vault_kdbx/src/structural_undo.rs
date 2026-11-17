//! Witnessed inverse commands. Recipes retain only bounded IDs/metadata/digests;
//! every inverse produces a new candidate and a new inverse, never a vault rollback.
use super::*;
use keepass::db::{Database, EntryId, GroupId, Times};
use sha2::{Digest, Sha256};
use std::collections::{BTreeMap, BTreeSet, VecDeque};
use vault_domain::VaultMutation as M;
use vault_domain::structural_undo::*;
type Atom = StructuralInverseAtom;
type Placement = StructuralPlacement;
type Kind = StructuralNodeKind;

fn entry_id(id: &str) -> Result<EntryId, CoreError> {
    Ok(EntryId::from_uuid(
        id.parse().map_err(|_| CoreError::InvalidArgument)?,
    ))
}
fn group_id(id: &str) -> Result<GroupId, CoreError> {
    Ok(GroupId::from_uuid(
        id.parse().map_err(|_| CoreError::InvalidArgument)?,
    ))
}
fn digest_strings<'a>(domain: &[u8], values: impl Iterator<Item = &'a str>) -> [u8; 32] {
    let mut hash = Sha256::new();
    hash.update(domain);
    for value in values {
        hash.update((value.len() as u64).to_le_bytes());
        hash.update(value.as_bytes());
    }
    hash.finalize().into()
}
fn tags_digest(tags: &[String]) -> [u8; 32] {
    digest_strings(b"structural-tags-v1", tags.iter().map(String::as_str))
}
fn group_metadata_digest(name: &str, tags: &[String]) -> [u8; 32] {
    let mut hash = Sha256::new();
    hash.update(b"structural-group-meta-v1");
    hash.update((name.len() as u64).to_le_bytes());
    hash.update(name.as_bytes());
    hash.update(tags_digest(tags));
    hash.finalize().into()
}
fn placement(db: &Database, kind: Kind, id: &str) -> Result<Placement, CoreError> {
    let (parent, slot, canonical_id, previous) = match kind {
        Kind::Entry => {
            let entry = db.entry(entry_id(id)?).ok_or(CoreError::NotFound)?;
            let parent = entry.parent();
            let slot = parent
                .entry_ids()
                .position(|i| i == entry.id())
                .ok_or(CoreError::InvalidDatabase)?;
            (
                parent.id(),
                slot,
                entry.id().uuid().to_string(),
                entry.previous_parent().map(|group| group.id()),
            )
        }
        Kind::Group => {
            let group = db.group(group_id(id)?).ok_or(CoreError::NotFound)?;
            let parent = group.parent().ok_or(CoreError::InvalidArgument)?;
            let excluded = recycle::bin(db);
            let slot = parent
                .group_ids()
                .filter(|g| Some(*g) != excluded)
                .position(|i| i == group.id())
                .ok_or(CoreError::InvalidArgument)?;
            (
                parent.id(),
                slot,
                group.id().uuid().to_string(),
                group.previous_parent().map(|group| group.id()),
            )
        }
    };
    Ok(Placement {
        kind,
        id: canonical_id,
        parent: parent.uuid().to_string(),
        recycle_previous_parent: previous
            .filter(|_| recycle::bin(db) == Some(parent))
            .map(|id| id.uuid().to_string()),
        slot: u32::try_from(slot).map_err(|_| CoreError::ResourceLimit)?,
    })
}
fn same_placement(a: &Placement, b: &Placement) -> bool {
    a.kind == b.kind
        && a.id == b.id
        && a.parent == b.parent
        && a.slot == b.slot
        && a.recycle_previous_parent == b.recycle_previous_parent
}
fn action_kind(mutation: M<'_>) -> Option<StructuralActionKind> {
    use StructuralActionKind as K;
    Some(match mutation {
        M::MoveEntry { .. } => K::EntryMove,
        M::AddTags { .. } | M::RemoveTags { .. } => K::EntryTags,
        M::TrashEntry { .. } => K::EntryTrash,
        M::RestoreEntry { .. } => K::EntryRestore,
        M::CopyEntry { .. } => K::EntryCopy,
        M::CreateGroup { .. } => K::GroupCreate,
        M::RenameGroup { .. } => K::GroupRename,
        M::MoveGroup { .. } => K::GroupMove,
        M::TrashGroup { .. } => K::GroupTrash,
        M::RestoreGroup { .. } => K::GroupRestore,
        // The typed entry endpoint wraps even one command in Batch. Preserve
        // its actual action so menus describe a single move/tag/copy precisely.
        M::Batch { operations } if operations.len() == 1 => return action_kind(operations[0]),
        M::Batch { operations }
            if operations.len() > 1 && operations.iter().all(|m| action_kind(*m).is_some()) =>
        {
            K::Batch
        }
        _ => return None,
    })
}
fn metadata_precharge(db: &Database, mutation: M<'_>) -> Result<usize, CoreError> {
    let mut bytes = 16 * 1024usize;
    fn add(bytes: &mut usize, amount: usize) -> Result<(), CoreError> {
        *bytes = bytes
            .checked_add(amount)
            .filter(|v| *v <= MAX_STRUCTURAL_RECEIPT_BYTES)
            .ok_or(CoreError::ResourceLimit)?;
        Ok(())
    }
    fn one(db: &Database, mutation: M<'_>, bytes: &mut usize) -> Result<(), CoreError> {
        add(bytes, 2048)?;
        match mutation {
            M::Batch { operations } => {
                let mut identities = BTreeSet::new();
                for operation in operations {
                    let id = match operation {
                        M::MoveEntry { id, .. }
                        | M::CopyEntry { id }
                        | M::TrashEntry { id }
                        | M::RestoreEntry { id, .. }
                        | M::AddTags { id, .. }
                        | M::RemoveTags { id, .. }
                        | M::MoveGroup { id, .. }
                        | M::TrashGroup { id }
                        | M::RestoreGroup { id, .. }
                        | M::RenameGroup { id, .. } => id,
                        _ => return Err(CoreError::InvalidArgument),
                    };
                    // Different accepted UUID spellings still identify one node.
                    // Never accept a forward batch whose inverse has duplicates.
                    if !identities.insert(entry_id(id)?.uuid()) {
                        return Err(CoreError::InvalidArgument);
                    }
                    one(db, *operation, bytes)?;
                }
            }
            M::AddTags { id, tags } | M::RemoveTags { id, tags } => {
                let entry = db.entry(entry_id(id)?).ok_or(CoreError::NotFound)?;
                for tag in entry.tags.iter().chain(tags) {
                    add(
                        bytes,
                        tag.len()
                            .checked_mul(4)
                            .and_then(|v| v.checked_add(128))
                            .ok_or(CoreError::ResourceLimit)?,
                    )?;
                }
            }
            M::RenameGroup { id, name, tags } => {
                let group = db.group(group_id(id)?).ok_or(CoreError::NotFound)?;
                add(bytes, group.name.len().saturating_mul(4))?;
                add(bytes, name.len().saturating_mul(4))?;
                for tag in group.tags.iter().chain(tags.unwrap_or(&[])) {
                    add(bytes, tag.len().saturating_mul(4).saturating_add(128))?;
                }
            }
            M::CreateGroup { name, .. } => add(bytes, name.len().saturating_mul(4))?,
            _ => {}
        }
        Ok(())
    }
    one(db, mutation, &mut bytes)?;
    Ok(bytes)
}
fn scratch(document: &KdbxDocument, metadata: usize) -> Result<resident::Lease, CoreError> {
    let nodes = document
        .database
        .iter_all_entries()
        .count()
        .checked_add(document.database.iter_all_groups().count())
        .ok_or(CoreError::ResourceLimit)?;
    let bytes = metadata
        .checked_add(nodes.checked_mul(128).ok_or(CoreError::ResourceLimit)?)
        .and_then(|v| v.checked_add(document_charge(document).ok()? / 4))
        .ok_or(CoreError::ResourceLimit)?;
    let mut lease = document._resident.fork()?;
    lease.shrink(0)?;
    lease.grow(bytes)?;
    Ok(lease)
}
fn tags_atom(id: &str, before: &[String], after: &[String]) -> Atom {
    Atom::Tags {
        id: id.to_owned(),
        expected: tags_digest(after),
        remove: after
            .iter()
            .filter(|t| !before.contains(t))
            .cloned()
            .collect(),
        insert: before
            .iter()
            .enumerate()
            .filter(|(_, t)| !after.contains(t))
            .map(|(index, tag)| StructuralTagInsertion {
                tag: tag.clone(),
                index: index as u32,
            })
            .collect(),
    }
}
fn atom_target(atom: &Atom) -> Option<(Kind, &str)> {
    match atom {
        Atom::Place { target, .. } => Some((target.kind, &target.id)),
        Atom::RemoveCreatedEntry { id, .. } | Atom::RestoreCreatedEntry { id, .. } => {
            Some((Kind::Entry, id))
        }
        Atom::RemoveCreatedGroup { id, .. } | Atom::RestoreCreatedGroup { id, .. } => {
            Some((Kind::Group, id))
        }
        _ => None,
    }
}
fn parent_witness(
    db: &Database,
    parent: &str,
    targets: &BTreeSet<String>,
) -> Result<StructuralParentWitness, CoreError> {
    let group = db.group(group_id(parent)?).ok_or(CoreError::NotFound)?;
    let entries: Vec<_> = group
        .entry_ids()
        .map(|id| id.uuid().to_string())
        .filter(|id| !targets.contains(id))
        .collect();
    let excluded = recycle::bin(db);
    let groups: Vec<_> = group
        .group_ids()
        .filter(|id| Some(*id) != excluded)
        .map(|id| id.uuid().to_string())
        .filter(|id| !targets.contains(id))
        .collect();
    Ok(StructuralParentWitness {
        parent: parent.to_owned(),
        entry_order_digest: digest_strings(
            b"structural-entry-order-v1",
            entries.iter().map(String::as_str),
        ),
        group_order_digest: digest_strings(
            b"structural-group-order-v1",
            groups.iter().map(String::as_str),
        ),
    })
}
fn seal_step(db: &Database, atoms: Vec<Atom>) -> Result<StructuralInverse, CoreError> {
    let targets = atoms
        .iter()
        .filter_map(atom_target)
        .map(|(_, id)| id.to_owned())
        .collect();
    let mut parents = BTreeSet::new();
    for atom in &atoms {
        match atom {
            Atom::Place { expected, target } => {
                parents.insert(expected.parent.clone());
                parents.insert(target.parent.clone());
            }
            Atom::RestoreCreatedEntry { placement, .. }
            | Atom::RestoreCreatedGroup { placement, .. } => {
                parents.insert(placement.parent.clone());
            }
            Atom::RemoveCreatedEntry { id, .. } => {
                parents.insert(placement(db, Kind::Entry, id)?.parent);
            }
            Atom::RemoveCreatedGroup { id, .. } => {
                parents.insert(placement(db, Kind::Group, id)?.parent);
            }
            _ => {}
        }
    }
    let parents = parents
        .iter()
        .map(|parent| parent_witness(db, parent, &targets))
        .collect::<Result<_, _>>()?;
    Ok(StructuralInverse { atoms, parents })
}
fn record(
    before: &Database,
    after: &Database,
    mutation: M<'_>,
    kind: StructuralActionKind,
) -> Result<StructuralReceipt, CoreError> {
    let mut new_entries = BTreeMap::<String, VecDeque<String>>::new();
    for group in after.iter_all_groups() {
        let ids = group
            .entry_ids()
            .filter(|id| before.entry(*id).is_none())
            .map(|id| id.uuid().to_string())
            .collect();
        new_entries.insert(group.id().uuid().to_string(), ids);
    }
    let mut atoms = Vec::new();
    fn one(
        before: &Database,
        after: &Database,
        mutation: M<'_>,
        new_entries: &mut BTreeMap<String, VecDeque<String>>,
        atoms: &mut Vec<Atom>,
    ) -> Result<(), CoreError> {
        match mutation {
            M::Batch { operations } => {
                for operation in operations {
                    one(before, after, *operation, new_entries, atoms)?;
                }
            }
            M::MoveEntry { id, .. } | M::TrashEntry { id } | M::RestoreEntry { id, .. } => atoms
                .push(Atom::Place {
                    expected: placement(after, Kind::Entry, id)?,
                    target: placement(before, Kind::Entry, id)?,
                }),
            M::MoveGroup { id, .. } | M::TrashGroup { id } | M::RestoreGroup { id, .. } => atoms
                .push(Atom::Place {
                    expected: placement(after, Kind::Group, id)?,
                    target: placement(before, Kind::Group, id)?,
                }),
            M::AddTags { id, .. } | M::RemoveTags { id, .. } => atoms.push(tags_atom(
                id,
                &before.entry(entry_id(id)?).ok_or(CoreError::NotFound)?.tags,
                &after.entry(entry_id(id)?).ok_or(CoreError::NotFound)?.tags,
            )),
            M::RenameGroup { id, .. } => {
                let a = before.group(group_id(id)?).ok_or(CoreError::NotFound)?;
                let b = after.group(group_id(id)?).ok_or(CoreError::NotFound)?;
                atoms.push(Atom::GroupMetadata {
                    id: id.to_owned(),
                    expected: group_metadata_digest(&b.name, &b.tags),
                    name: a.name.clone(),
                    tags: a.tags.clone(),
                });
            }
            M::CreateGroup { .. } => {
                let mut created = after
                    .iter_all_groups()
                    .filter(|g| before.group(g.id()).is_none());
                let group = created.next().ok_or(CoreError::Internal)?;
                if created.next().is_some()
                    || after.deleted_objects.contains_key(&group.id().uuid())
                {
                    return Err(CoreError::Conflict);
                }
                atoms.push(Atom::RemoveCreatedGroup {
                    id: group.id().uuid().to_string(),
                    payload: after
                        .current_group_payload_digest(group.id())
                        .ok_or(CoreError::InvalidDatabase)?,
                });
            }
            M::CopyEntry { id } => {
                let source = before.entry(entry_id(id)?).ok_or(CoreError::NotFound)?;
                let created = new_entries
                    .get_mut(&source.parent().id().uuid().to_string())
                    .and_then(VecDeque::pop_front)
                    .ok_or(CoreError::Internal)?;
                atoms.push(Atom::RemoveCreatedEntry {
                    id: created.clone(),
                    source: id.to_owned(),
                    payload: after
                        .current_entry_payload_digest(entry_id(&created)?)
                        .ok_or(CoreError::InvalidDatabase)?,
                });
            }
            _ => return Err(CoreError::UnsupportedFormat),
        }
        Ok(())
    }
    one(before, after, mutation, &mut new_entries, &mut atoms)?;
    let affected = u32::try_from(atoms.len()).map_err(|_| CoreError::ResourceLimit)?;
    let receipt = StructuralReceipt {
        kind,
        affected,
        inverse: vec![seal_step(after, atoms)?],
    };
    receipt.retained_bytes()?;
    Ok(receipt)
}
fn finish(
    staged: KdbxDocument,
    receipt: StructuralReceipt,
) -> Result<vault_application::StagedStructuralEdit, CoreError> {
    receipt.retained_bytes()?;
    let encrypted = session_codec::encode(&staged)?;
    Ok(vault_application::StagedStructuralEdit {
        edit: vault_application::StagedEdit {
            document: Box::new(staged),
            encrypted,
        },
        receipt: Some(receipt),
    })
}
pub(super) fn stage_recorded(
    document: &KdbxDocument,
    mutation: M<'_>,
) -> Result<vault_application::StagedStructuralEdit, CoreError> {
    let Some(kind) = action_kind(mutation) else {
        return Ok(vault_application::StagedStructuralEdit {
            edit: structure::stage(document, mutation)?,
            receipt: None,
        });
    };
    let metadata = metadata_precharge(&document.database, mutation)?;
    let _scratch = scratch(document, metadata)?;
    let staged = structure::stage_model(document, mutation)?;
    let receipt = record(&document.database, &staged.database, mutation, kind)?;
    finish(staged, receipt)
}

fn check_step(db: &Database, step: &StructuralInverse) -> Result<(), CoreError> {
    let targets = step
        .atoms
        .iter()
        .filter_map(atom_target)
        .map(|(_, id)| id.to_owned())
        .collect();
    let mut seen = BTreeSet::new();
    for atom in &step.atoms {
        let id = match atom {
            Atom::Place { target, .. } => &target.id,
            Atom::Tags { id, .. }
            | Atom::GroupMetadata { id, .. }
            | Atom::RemoveCreatedEntry { id, .. }
            | Atom::RestoreCreatedEntry { id, .. }
            | Atom::RemoveCreatedGroup { id, .. }
            | Atom::RestoreCreatedGroup { id, .. } => id,
        };
        if !seen.insert(id) {
            return Err(CoreError::Conflict);
        }
        match atom {
            Atom::Place { expected, target } => {
                if expected.kind != target.kind
                    || expected.id != target.id
                    || !same_placement(&placement(db, expected.kind, &expected.id)?, expected)
                {
                    return Err(CoreError::Conflict);
                }
                let parent = db
                    .group(group_id(&target.parent)?)
                    .ok_or(CoreError::NotFound)?;
                if target.kind == Kind::Group
                    && (group_id(&target.id)? == db.root().id()
                        || Some(group_id(&target.id)?) == recycle::bin(db))
                {
                    return Err(CoreError::InvalidArgument);
                }
                let _ = parent;
            }
            Atom::Tags {
                id,
                expected,
                remove,
                insert,
            } => {
                let entry = db.entry(entry_id(id)?).ok_or(CoreError::NotFound)?;
                if tags_digest(&entry.tags) != *expected
                    || remove.iter().any(|t| !entry.tags.contains(t))
                    || insert.iter().any(|t| entry.tags.contains(&t.tag))
                {
                    return Err(CoreError::Conflict);
                }
            }
            Atom::GroupMetadata { id, expected, .. } => {
                let group = db.group(group_id(id)?).ok_or(CoreError::NotFound)?;
                if group_metadata_digest(&group.name, &group.tags) != *expected {
                    return Err(CoreError::Conflict);
                }
            }
            Atom::RemoveCreatedEntry { id, payload, .. } => {
                if db.current_entry_payload_digest(entry_id(id)?) != Some(*payload) {
                    return Err(CoreError::Conflict);
                }
            }
            Atom::RemoveCreatedGroup { id, payload } => {
                let group = db.group(group_id(id)?).ok_or(CoreError::NotFound)?;
                if group.id() == db.root().id()
                    || Some(group.id()) == recycle::bin(db)
                    || group.entry_ids().next().is_some()
                    || group.group_ids().next().is_some()
                    || db.current_group_payload_digest(group.id()) != Some(*payload)
                {
                    return Err(CoreError::Conflict);
                }
            }
            Atom::RestoreCreatedEntry {
                id,
                source,
                placement,
                payload,
                owned_tombstone,
            } => {
                if placement.id != *id
                    || placement.kind != Kind::Entry
                    || db.entry(entry_id(id)?).is_some()
                    || db.group(group_id(id)?).is_some()
                    || db.current_entry_payload_digest(entry_id(source)?) != Some(*payload)
                    || !owned_tombstone_matches(db, id, *owned_tombstone)?
                {
                    return Err(CoreError::Conflict);
                }
            }
            Atom::RestoreCreatedGroup {
                id,
                placement,
                owned_tombstone,
                ..
            } => {
                if placement.id != *id
                    || placement.kind != Kind::Group
                    || db.group(group_id(id)?).is_some()
                    || db.entry(entry_id(id)?).is_some()
                    || !owned_tombstone_matches(db, id, *owned_tombstone)?
                {
                    return Err(CoreError::Conflict);
                }
            }
        }
    }
    for parent in &step.parents {
        let actual = parent_witness(db, &parent.parent, &targets)?;
        if actual.entry_order_digest != parent.entry_order_digest
            || actual.group_order_digest != parent.group_order_digest
        {
            return Err(CoreError::Conflict);
        }
    }
    Ok(())
}
fn owned_tombstone_matches(
    db: &Database,
    id: &str,
    timestamp: Option<i64>,
) -> Result<bool, CoreError> {
    let uuid = entry_id(id)?.uuid();
    Ok(db
        .deleted_objects
        .get(&uuid)
        .is_some_and(|actual| actual.map(|t| t.and_utc().timestamp()) == timestamp))
}
fn tombstone(db: &Database, id: &str) -> Result<Option<i64>, CoreError> {
    db.deleted_objects
        .get(&entry_id(id)?.uuid())
        .map(|date| date.map(|t| t.and_utc().timestamp()))
        .ok_or(CoreError::Internal)
}

fn apply_step(db: &mut Database, step: &StructuralInverse) -> Result<StructuralInverse, CoreError> {
    check_step(db, step)?;
    // Capture every original slot before removing any sibling. Sequential
    // deletion shifts later indexes and would give batch redo duplicate slots.
    let mut removed_placements = BTreeMap::new();
    for atom in &step.atoms {
        match atom {
            Atom::RemoveCreatedEntry { id, .. } => {
                removed_placements.insert(id.clone(), placement(db, Kind::Entry, id)?);
            }
            Atom::RemoveCreatedGroup { id, .. } => {
                removed_placements.insert(id.clone(), placement(db, Kind::Group, id)?);
            }
            _ => {}
        }
    }
    let mut next = Vec::with_capacity(step.atoms.len());
    let mut entry_places = Vec::new();
    let mut group_places = Vec::new();
    let mut created_entries = Vec::new();
    let mut created_groups = Vec::new();
    for atom in &step.atoms {
        match atom {
            Atom::Place { expected, target } => {
                if target.kind == Kind::Entry {
                    entry_places.push((
                        entry_id(&target.id)?,
                        group_id(&target.parent)?,
                        target.slot as usize,
                    ));
                } else {
                    group_places.push((
                        group_id(&target.id)?,
                        group_id(&target.parent)?,
                        target.slot as usize,
                    ));
                }
                next.push(Atom::Place {
                    expected: target.clone(),
                    target: expected.clone(),
                });
            }
            Atom::Tags {
                id, remove, insert, ..
            } => {
                let old = db
                    .entry(entry_id(id)?)
                    .ok_or(CoreError::NotFound)?
                    .tags
                    .clone();
                let mut changed = old.clone();
                changed.retain(|t| !remove.contains(t));
                let mut insertion = insert.clone();
                insertion.sort_by_key(|t| t.index);
                for tag in insertion {
                    if tag.index as usize > changed.len() {
                        return Err(CoreError::Conflict);
                    }
                    changed.insert(tag.index as usize, tag.tag);
                }
                if old != changed {
                    {
                        let mut entry = db.entry_mut(entry_id(id)?).ok_or(CoreError::NotFound)?;
                        let history = entry.history.take();
                        let previous = (*entry).clone();
                        entry.history = history;
                        entry.tags = changed.clone();
                        entry.times.last_modification = Some(Times::now());
                        entry.history.get_or_insert_default().append_entry(previous);
                    }
                    history::enforce_limits(db, entry_id(id)?)?;
                }
                next.push(tags_atom(id, &old, &changed));
            }
            Atom::GroupMetadata { id, name, tags, .. } => {
                let mut group = db.group_mut(group_id(id)?).ok_or(CoreError::NotFound)?;
                let old_name = group.name.clone();
                let old_tags = group.tags.clone();
                group.name = name.clone();
                group.tags = tags.clone();
                group.times.last_modification = Some(Times::now());
                next.push(Atom::GroupMetadata {
                    id: id.clone(),
                    expected: group_metadata_digest(name, tags),
                    name: old_name,
                    tags: old_tags,
                });
            }
            Atom::RemoveCreatedEntry {
                id,
                source,
                payload,
            } => {
                let old = removed_placements
                    .get(id)
                    .cloned()
                    .ok_or(CoreError::Internal)?;
                if !db.delete_entry_permanently(entry_id(id)?) {
                    return Err(CoreError::Conflict);
                }
                next.push(Atom::RestoreCreatedEntry {
                    id: id.clone(),
                    source: source.clone(),
                    placement: old,
                    payload: *payload,
                    owned_tombstone: tombstone(db, id)?,
                });
            }
            Atom::RestoreCreatedEntry {
                id,
                source,
                placement,
                payload,
                ..
            } => {
                db.deleted_objects.remove(&entry_id(id)?.uuid());
                if !db.copy_current_entry_with_id(
                    entry_id(source)?,
                    group_id(&placement.parent)?,
                    entry_id(id)?,
                ) {
                    return Err(CoreError::Conflict);
                }
                created_entries.push(entry_id(id)?);
                entry_places.push((
                    entry_id(id)?,
                    group_id(&placement.parent)?,
                    placement.slot as usize,
                ));
                next.push(Atom::RemoveCreatedEntry {
                    id: id.clone(),
                    source: source.clone(),
                    payload: *payload,
                });
            }
            Atom::RemoveCreatedGroup { id, .. } => {
                let old = removed_placements
                    .get(id)
                    .cloned()
                    .ok_or(CoreError::Internal)?;
                let group = db.group(group_id(id)?).ok_or(CoreError::NotFound)?;
                let name = group.name.clone();
                let tags = group.tags.clone();
                if !db.delete_group_permanently(group_id(id)?) {
                    return Err(CoreError::Conflict);
                }
                next.push(Atom::RestoreCreatedGroup {
                    id: id.clone(),
                    placement: old,
                    name,
                    tags,
                    owned_tombstone: tombstone(db, id)?,
                });
            }
            Atom::RestoreCreatedGroup {
                id,
                placement,
                name,
                tags,
                ..
            } => {
                db.deleted_objects.remove(&group_id(id)?.uuid());
                {
                    let mut parent = db
                        .group_mut(group_id(&placement.parent)?)
                        .ok_or(CoreError::NotFound)?;
                    let mut created = parent
                        .add_group_with_id(group_id(id)?)
                        .map_err(|_| CoreError::Conflict)?;
                    created.name = name.clone();
                    created.tags = tags.clone();
                }
                created_groups.push(group_id(id)?);
                group_places.push((
                    group_id(id)?,
                    group_id(&placement.parent)?,
                    placement.slot as usize,
                ));
                let payload = db
                    .current_group_payload_digest(group_id(id)?)
                    .ok_or(CoreError::InvalidDatabase)?;
                next.push(Atom::RemoveCreatedGroup {
                    id: id.clone(),
                    payload,
                });
            }
        }
    }
    if !db.place_entries_exact(&entry_places, &created_entries)
        || !db.place_groups_exact(&group_places, recycle::bin(db), &created_groups)
    {
        return Err(CoreError::Conflict);
    }
    // New receipts capture actual resulting placements (including simultaneous
    // multi-target order), not a replay of stale caller-provided indexes.
    let bin = recycle::bin(db);
    for atom in &step.atoms {
        if let Atom::Place { target, .. } = atom {
            if Some(group_id(&target.parent)?) == bin {
                let previous = target
                    .recycle_previous_parent
                    .as_deref()
                    .map(group_id)
                    .transpose()?;
                match target.kind {
                    Kind::Entry => {
                        db.restore_entry_previous_parent(entry_id(&target.id)?, previous)
                    }
                    Kind::Group => {
                        db.restore_group_previous_parent(group_id(&target.id)?, previous)
                    }
                }
            }
        }
    }
    for atom in &mut next {
        if let Atom::Place { expected, .. } = atom {
            *expected = placement(db, expected.kind, &expected.id)?;
        }
    }
    seal_step(db, next)
}

pub(super) fn requires_snapshot(
    document: &KdbxDocument,
    receipt: &StructuralReceipt,
) -> Result<bool, CoreError> {
    receipt.retained_bytes()?;
    if receipt.requires_snapshot() {
        return Ok(true);
    }
    let Some(bin) = recycle::bin(&document.database) else {
        return Ok(false);
    };
    let _ = bin;
    let mut first = None;
    let mut multiple = false;
    let mut returns_to_bin = false;
    for atom in receipt.inverse.iter().flat_map(|step| &step.atoms) {
        let id = match atom {
            Atom::Place { target, .. } => {
                returns_to_bin |=
                    recycle::is_recycled(&document.database, group_id(&target.parent)?);
                &target.id
            }
            Atom::Tags { id, .. }
            | Atom::GroupMetadata { id, .. }
            | Atom::RemoveCreatedEntry { id, .. }
            | Atom::RestoreCreatedEntry { id, .. }
            | Atom::RemoveCreatedGroup { id, .. }
            | Atom::RestoreCreatedGroup { id, .. } => id,
        };
        match first {
            None => first = Some(id),
            Some(before) if before != id => multiple = true,
            _ => {}
        }
    }
    Ok(multiple && returns_to_bin)
}
pub(super) fn stage_inverse(
    document: &KdbxDocument,
    receipt: &StructuralReceipt,
) -> Result<vault_application::StagedStructuralEdit, CoreError> {
    let retained = receipt.retained_bytes()?;
    if document.session_key.is_none() {
        return Err(CoreError::UnsupportedFormat);
    }
    let _scratch = scratch(
        document,
        retained.checked_mul(2).ok_or(CoreError::ResourceLimit)?,
    )?;
    let mut growth = 65536usize
        .checked_add(retained.saturating_mul(4))
        .ok_or(CoreError::ResourceLimit)?;
    for atom in receipt.inverse.iter().flat_map(|step| &step.atoms) {
        let id = match atom {
            Atom::Tags { id, .. } => Some(id),
            Atom::RestoreCreatedEntry { source, .. } => Some(source),
            _ => None,
        };
        if let Some(id) = id {
            let entry = document
                .database
                .entry(entry_id(id)?)
                .ok_or(CoreError::NotFound)?;
            let fee = entry
                .attachment_edit_allocation_charge(0, 0)
                .ok_or(CoreError::ResourceLimit)?;
            growth = growth.checked_add(fee).ok_or(CoreError::ResourceLimit)?;
        }
    }
    growth = growth
        .checked_add(
            document
                .database
                .iter_all_entries()
                .count()
                .saturating_mul(std::mem::size_of::<keepass::db::Entry>() + 128)
                .saturating_mul(4),
        )
        .and_then(|v| {
            v.checked_add(
                document
                    .database
                    .iter_all_groups()
                    .count()
                    .saturating_mul(std::mem::size_of::<keepass::db::Group>() + 128)
                    .saturating_mul(4),
            )
        })
        .ok_or(CoreError::ResourceLimit)?;
    let mut lease = document._resident.fork()?;
    lease.grow(growth)?;
    let mut staged = KdbxDocument {
        authentication: authentication::Authentication::default(),
        database: document.database.clone(),
        session_key: document.session_key.as_ref().map(|k| k.fork_for_edit()),
        order: document.order.clone(),
        restrictions: document.restrictions.clone(),
        #[cfg(feature = "dev-fixtures")]
        fixture_mode: None,
        _resident: lease,
    };
    let mut next = Vec::with_capacity(receipt.inverse.len());
    for step in &receipt.inverse {
        next.push(apply_step(&mut staged.database, step)?);
    }
    next.reverse();
    staged.order = staged
        .database
        .iter_all_entries()
        .map(|entry| entry.id())
        .collect();
    staged.order.sort_unstable_by_key(|id| id.uuid());
    let actual = document_charge(&staged)?;
    if actual > staged._resident.charged() {
        return Err(CoreError::ResourceLimit);
    }
    staged._resident.shrink(actual)?;
    finish(
        staged,
        StructuralReceipt {
            kind: receipt.kind,
            affected: receipt.affected,
            inverse: next,
        },
    )
}

#[cfg(test)]
mod tests {
    use super::*;
    use keepass::db::{Value, fields};
    const PASSWORD: &str = "synthetic-structural-inverse-only";
    fn fixture() -> KdbxDocument {
        let mut db = Database::new();
        db.config.kdf_config = keepass::config::KdfConfig::Aes { rounds: 10 };
        db.meta.history_max_items = Some(-1);
        db.meta.history_max_size = Some(-1);
        db.meta.recyclebin_enabled = Some(true);
        let root = db.root().id();
        let left = {
            let mut parent = db.root_mut();
            let mut group = parent.add_group();
            group.name = "left".into();
            group.id()
        };
        let right = {
            let mut parent = db.root_mut();
            let mut group = parent.add_group();
            group.name = "right".into();
            group.id()
        };
        {
            let mut parent = db.group_mut(left).unwrap();
            let mut child = parent.add_group();
            child.name = "child".into();
        }
        for (parent, label) in [
            (left, "one"),
            (left, "two"),
            (left, "three"),
            (right, "other"),
            (root, "sentinel"),
        ] {
            let mut group = db.group_mut(parent).unwrap();
            let mut entry = group.add_entry();
            entry.set_unprotected(fields::TITLE, label);
            entry.set_protected(fields::PASSWORD, "synthetic private payload");
            entry.tags = vec!["shared".into(), label.into()];
            entry.set_icon_builtin(23);
            entry.add_attachment("current.bin", Value::protected(vec![0, 1, 255, 7]));
            let old = (*entry).clone();
            entry.history.get_or_insert_default().append_entry(old);
        }
        let mut bytes = Vec::new();
        db.save(&mut bytes, DatabaseKey::new().with_password(PASSWORD))
            .unwrap();
        open(&bytes)
    }
    fn open(bytes: &[u8]) -> KdbxDocument {
        let credentials = UnlockCredentials {
            password: Some(PASSWORD),
            keyfile: None,
        };
        let key = session_codec::SessionKey::new(&credentials).unwrap();
        let mut doc = decode_document(bytes, credentials).unwrap();
        doc.session_key = Some(key);
        doc
    }
    fn forward(doc: &KdbxDocument, mutation: M<'_>) -> (KdbxDocument, StructuralReceipt) {
        let staged = stage_recorded(doc, mutation).unwrap();
        let reopened = open(&staged.edit.encrypted);
        (reopened, staged.receipt.unwrap())
    }
    fn inverse(
        doc: &KdbxDocument,
        receipt: &StructuralReceipt,
    ) -> (KdbxDocument, StructuralReceipt) {
        let staged = stage_inverse(doc, receipt).unwrap();
        let reopened = open(&staged.edit.encrypted);
        (reopened, staged.receipt.unwrap())
    }
    fn group(doc: &KdbxDocument, name: &str) -> String {
        doc.database
            .iter_all_groups()
            .find(|g| g.name == name)
            .unwrap()
            .id()
            .uuid()
            .to_string()
    }
    fn entry(doc: &KdbxDocument, name: &str) -> String {
        doc.database
            .iter_all_entries()
            .find(|e| e.get(fields::TITLE) == Some(name))
            .unwrap()
            .id()
            .uuid()
            .to_string()
    }
    fn order(doc: &KdbxDocument, parent: &str) -> Vec<String> {
        doc.database
            .group(group_id(parent).unwrap())
            .unwrap()
            .entry_ids()
            .map(|id| id.uuid().to_string())
            .collect()
    }
    fn charge(doc: &mut KdbxDocument) {
        let actual = document_charge(doc).unwrap();
        if actual > doc._resident.charged() {
            doc._resident
                .grow(actual - doc._resident.charged())
                .unwrap();
        }
    }

    #[test]
    fn structural_entry_batch_move_undo_redo_preserves_slots_payloads_and_unselected_siblings() {
        let doc = fixture();
        let left = group(&doc, "left");
        let right = group(&doc, "right");
        let one = entry(&doc, "one");
        let three = entry(&doc, "three");
        let before = order(&doc, &left);
        let original = doc.database.clone();
        let operations = [
            M::MoveEntry {
                id: &one,
                group: &right,
            },
            M::MoveEntry {
                id: &three,
                group: &right,
            },
        ];
        let (moved, undo) = forward(
            &doc,
            M::Batch {
                operations: &operations,
            },
        );
        assert!(doc.database == original);
        assert!(undo.affected == 2 && undo.kind == StructuralActionKind::Batch);
        for id in [&one, &three] {
            assert!(
                moved
                    .database
                    .current_entry_payload_digest(entry_id(id).unwrap())
                    == doc
                        .database
                        .current_entry_payload_digest(entry_id(id).unwrap())
            );
        }
        let (undone, redo) = inverse(&moved, &undo);
        assert!(order(&undone, &left) == before);
        assert!(
            undone
                .database
                .entry(entry_id(&one).unwrap())
                .unwrap()
                .previous_parent()
                .unwrap()
                .id()
                == group_id(&right).unwrap()
        );
        let (redone, next) = inverse(&undone, &redo);
        assert!(order(&redone, &right) == order(&moved, &right));
        let (again, _) = inverse(&redone, &next);
        assert!(order(&again, &left) == before);
        let sentinel = entry(&doc, "sentinel");
        assert!(
            doc.database
                .current_entry_payload_digest(entry_id(&sentinel).unwrap())
                == redone
                    .database
                    .current_entry_payload_digest(entry_id(&sentinel).unwrap())
        );
    }

    #[test]
    fn structural_equivalent_uuid_aliases_are_duplicate_batch_targets_before_staging() {
        let doc = fixture();
        let id = entry(&doc, "one");
        let alias = id.replace('-', "").to_uppercase();
        let right = group(&doc, "right");
        let original = doc.database.clone();
        let operations = [
            M::MoveEntry {
                id: &id,
                group: &right,
            },
            M::MoveEntry {
                id: &alias,
                group: &right,
            },
        ];
        assert!(matches!(
            stage_recorded(
                &doc,
                M::Batch {
                    operations: &operations
                }
            ),
            Err(CoreError::InvalidArgument)
        ));
        assert!(doc.database == original);
    }
    #[test]
    fn structural_single_uuid_alias_move_keeps_canonical_receipt_and_roundtrips_inverse() {
        let doc = fixture();
        let id = entry(&doc, "one");
        let alias = id.replace('-', "").to_uppercase();
        let left = group(&doc, "left");
        let right = group(&doc, "right");
        let right_alias = right.replace('-', "").to_uppercase();
        let (moved, undo) = forward(
            &doc,
            M::MoveEntry {
                id: &alias,
                group: &right_alias,
            },
        );
        assert!(
            matches!(&undo.inverse[0].atoms[0], Atom::Place { expected, target } if expected.id == id && target.id == id)
        );
        let (restored, redo) = inverse(&moved, &undo);
        assert!(order(&restored, &left) == order(&doc, &left));
        let (again, _) = inverse(&restored, &redo);
        assert!(order(&again, &right) == order(&moved, &right));
    }

    #[test]
    fn structural_single_entry_batch_keeps_concrete_action_through_saved_undo_redo() {
        let doc = fixture();
        let id = entry(&doc, "one");
        let right = group(&doc, "right");
        let additions = vec!["single-added".to_owned()];
        let removals = vec!["shared".to_owned()];
        let cases = [
            (
                M::MoveEntry {
                    id: &id,
                    group: &right,
                },
                StructuralActionKind::EntryMove,
            ),
            (
                M::AddTags {
                    id: &id,
                    tags: &additions,
                },
                StructuralActionKind::EntryTags,
            ),
            (
                M::RemoveTags {
                    id: &id,
                    tags: &removals,
                },
                StructuralActionKind::EntryTags,
            ),
            (M::TrashEntry { id: &id }, StructuralActionKind::EntryTrash),
            (M::CopyEntry { id: &id }, StructuralActionKind::EntryCopy),
        ];
        for (operation, kind) in cases {
            let (saved, undo) = forward(
                &doc,
                M::Batch {
                    operations: &[operation],
                },
            );
            assert!(undo.kind == kind && undo.affected == 1);
            let (undone, redo) = inverse(&saved, &undo);
            assert!(redo.kind == kind && redo.affected == 1);
            let (_, next) = inverse(&undone, &redo);
            assert!(next.kind == kind && next.affected == 1);
        }
        let (trashed, _) = forward(&doc, M::TrashEntry { id: &id });
        let (restored, undo) = forward(
            &trashed,
            M::Batch {
                operations: &[M::RestoreEntry {
                    id: &id,
                    destination: None,
                }],
            },
        );
        assert!(undo.kind == StructuralActionKind::EntryRestore && undo.affected == 1);
        let (_, redo) = inverse(&restored, &undo);
        assert!(redo.kind == StructuralActionKind::EntryRestore && redo.affected == 1);
    }

    #[test]
    fn structural_group_move_and_rename_inverse_preserve_descendants_and_metadata() {
        let doc = fixture();
        let left = group(&doc, "left");
        let right = group(&doc, "right");
        let child = group(&doc, "child");
        let (moved, undo_move) = forward(
            &doc,
            M::MoveGroup {
                id: &left,
                parent: &right,
            },
        );
        let tags = vec!["changed".into(), "shared".into()];
        let (renamed, undo_name) = forward(
            &moved,
            M::RenameGroup {
                id: &left,
                name: "new group name",
                tags: Some(&tags),
            },
        );
        let (old_name, redo_name) = inverse(&renamed, &undo_name);
        assert!(
            old_name
                .database
                .group(group_id(&left).unwrap())
                .unwrap()
                .name
                == "left"
        );
        let (old_parent, redo_move) = inverse(&old_name, &undo_move);
        assert!(
            old_parent
                .database
                .group(group_id(&left).unwrap())
                .unwrap()
                .parent()
                .unwrap()
                .id()
                == doc.database.root().id()
        );
        assert!(
            old_parent
                .database
                .group(group_id(&child).unwrap())
                .unwrap()
                .parent()
                .unwrap()
                .id()
                == group_id(&left).unwrap()
        );
        let (new_parent, _) = inverse(&old_parent, &redo_move);
        let (new_name, _) = inverse(&new_parent, &redo_name);
        assert!(
            new_name
                .database
                .group(group_id(&left).unwrap())
                .unwrap()
                .tags
                == tags
        );
        for before in doc.database.iter_all_entries() {
            assert!(
                doc.database.current_entry_payload_digest(before.id())
                    == new_name.database.current_entry_payload_digest(before.id())
            );
        }
    }

    #[test]
    fn structural_tag_delta_has_new_history_and_respects_existing_limits_without_rollback() {
        let mut doc = fixture();
        doc.database.meta.history_max_items = Some(1);
        let id = entry(&doc, "one");
        let original_tags = doc
            .database
            .entry(entry_id(&id).unwrap())
            .unwrap()
            .tags
            .clone();
        let additions = vec!["shared".into(), "new".into()];
        let (added, undo) = forward(
            &doc,
            M::AddTags {
                id: &id,
                tags: &additions,
            },
        );
        let (removed, redo) = inverse(&added, &undo);
        let current = removed.database.entry(entry_id(&id).unwrap()).unwrap();
        assert!(current.tags == original_tags);
        assert!(current.history.as_ref().unwrap().get_entries().len() == 1);
        assert!(
            current.history.as_ref().unwrap().get_entries()[0]
                .tags
                .contains(&"new".to_owned())
        );
        let (again, _) = inverse(&removed, &redo);
        assert!(
            again
                .database
                .entry(entry_id(&id).unwrap())
                .unwrap()
                .tags
                .contains(&"new".to_owned())
        );
        let removals = vec!["shared".into(), "missing".into()];
        let (without, inverse_remove) = forward(
            &again,
            M::RemoveTags {
                id: &id,
                tags: &removals,
            },
        );
        let (restored, _) = inverse(&without, &inverse_remove);
        assert!(
            restored
                .database
                .entry(entry_id(&id).unwrap())
                .unwrap()
                .tags
                == again.database.entry(entry_id(&id).unwrap()).unwrap().tags
        );
    }

    #[test]
    fn structural_remove_tag_inverse_restores_existing_duplicate_tags_at_original_slots() {
        let mut doc = fixture();
        let id = entry(&doc, "one");
        let original = vec!["duplicate".into(), "kept".into(), "duplicate".into()];
        doc.database.entry_mut(entry_id(&id).unwrap()).unwrap().tags = original.clone();
        charge(&mut doc);
        let (removed, undo) = forward(
            &doc,
            M::RemoveTags {
                id: &id,
                tags: &["duplicate".into()],
            },
        );
        let (restored, redo) = inverse(&removed, &undo);
        assert!(
            restored
                .database
                .entry(entry_id(&id).unwrap())
                .unwrap()
                .tags
                == original
        );
        let (again, _) = inverse(&restored, &redo);
        assert!(
            again.database.entry(entry_id(&id).unwrap()).unwrap().tags == vec!["kept".to_owned()]
        );
    }

    #[test]
    fn structural_trash_restore_entry_and_group_retain_new_bin_and_respect_disabled_policy() {
        let doc = fixture();
        let left = group(&doc, "left");
        let one = entry(&doc, "one");
        let (trashed, undo_trash) = forward(&doc, M::TrashEntry { id: &one });
        let bin = recycle::bin(&trashed.database).unwrap();
        let (undone, redo_trash) = inverse(&trashed, &undo_trash);
        assert!(recycle::bin(&undone.database) == Some(bin));
        assert!(order(&undone, &left) == order(&doc, &left));
        let (mut trashed_again, _) = inverse(&undone, &redo_trash);
        trashed_again.database.meta.recyclebin_enabled = Some(false);
        let (restored, undo_restore) = forward(
            &trashed_again,
            M::RestoreEntry {
                id: &one,
                destination: None,
            },
        );
        let (back_in_bin, _) = inverse(&restored, &undo_restore);
        assert!(
            back_in_bin
                .entry_location(&one)
                .unwrap()
                .unwrap()
                .recycle_origin
                .unwrap()
                .available
        );
        assert!(back_in_bin.database.meta.recyclebin_enabled == Some(false));
        assert!(recycle::is_recycled(
            &back_in_bin.database,
            back_in_bin
                .database
                .entry(entry_id(&one).unwrap())
                .unwrap()
                .parent()
                .id()
        ));
        let (group_trash, undo_group) = forward(&undone, M::TrashGroup { id: &left });
        let (group_back, redo_group) = inverse(&group_trash, &undo_group);
        assert!(
            group_back
                .database
                .group(group_id(&left).unwrap())
                .unwrap()
                .parent()
                .unwrap()
                .id()
                == doc.database.root().id()
        );
        let (group_again, _) = inverse(&group_back, &redo_group);
        let (group_restored, undo_group_restore) = forward(
            &group_again,
            M::RestoreGroup {
                id: &left,
                destination: None,
            },
        );
        let (group_back_in_bin, _) = inverse(&group_restored, &undo_group_restore);
        assert!(recycle::is_recycled(
            &group_back_in_bin.database,
            group_id(&left).unwrap()
        ));
    }

    #[test]
    fn structural_batch_restore_inverse_requests_snapshot_even_for_disabled_nested_bin() {
        let doc = fixture();
        let left = group(&doc, "left");
        let one = entry(&doc, "one");
        let two = entry(&doc, "two");
        let root = doc.database.root().id().uuid().to_string();
        let (mut trashed, _) = forward(&doc, M::TrashGroup { id: &left });
        trashed.database.meta.recyclebin_enabled = Some(false);
        let operations = [
            M::RestoreEntry {
                id: &one,
                destination: Some(&root),
            },
            M::RestoreEntry {
                id: &two,
                destination: Some(&root),
            },
        ];
        let (restored, undo) = forward(
            &trashed,
            M::Batch {
                operations: &operations,
            },
        );
        assert!(requires_snapshot(&restored, &undo).unwrap());
        let (back, _) = inverse(&restored, &undo);
        assert!(
            back.database
                .entry(entry_id(&one).unwrap())
                .unwrap()
                .parent()
                .id()
                == group_id(&left).unwrap()
        );
        assert!(back.database.meta.recyclebin_enabled == Some(false));
    }

    #[test]
    fn structural_copy_multistep_tag_undo_tombstone_redo_has_stable_identity_and_resource_owners() {
        let doc = fixture();
        let one = entry(&doc, "one");
        let (copied, undo_copy) = forward(
            &doc,
            M::Batch {
                operations: &[M::CopyEntry { id: &one }],
            },
        );
        let copy = copied
            .database
            .iter_all_entries()
            .find(|e| doc.database.entry(e.id()).is_none())
            .unwrap()
            .id();
        let copy_id = copy.uuid().to_string();
        // KDBX serializes an empty History element; reopening represents it as
        // Some(empty). No inherited version is allowed across that boundary.
        assert!(
            copied
                .database
                .entry(copy)
                .unwrap()
                .history
                .as_ref()
                .map_or(0, |history| history.get_entries().len())
                == 0
        );
        assert!(
            copied.database.current_entry_payload_digest(copy)
                == doc
                    .database
                    .current_entry_payload_digest(entry_id(&one).unwrap())
        );
        let (tagged, undo_tag) = forward(
            &copied,
            M::AddTags {
                id: &copy_id,
                tags: &["added".into()],
            },
        );
        let (tag_undone, redo_tag) = inverse(&tagged, &undo_tag);
        assert!(
            tag_undone
                .database
                .entry(copy)
                .unwrap()
                .history
                .as_ref()
                .unwrap()
                .get_entries()
                .len()
                == 2
        );
        let (removed, redo_copy) = inverse(&tag_undone, &undo_copy);
        assert!(
            removed.database.entry(copy).is_none()
                && removed.database.deleted_objects.contains_key(&copy.uuid())
        );
        assert!(
            removed
                .database
                .entry(entry_id(&one).unwrap())
                .unwrap()
                .attachments_named()
                .next()
                .unwrap()
                .1
                .data
                .get()
                == &[0, 1, 255, 7]
        );
        let (restored, inverse_copy) = inverse(&removed, &redo_copy);
        assert!(
            restored.database.entry(copy).is_some()
                && !restored.database.deleted_objects.contains_key(&copy.uuid())
        );
        assert!(
            restored
                .database
                .entry(copy)
                .unwrap()
                .previous_parent()
                .is_none()
        );
        let (tag_again, _) = inverse(&restored, &redo_tag);
        assert!(
            tag_again
                .database
                .entry(copy)
                .unwrap()
                .tags
                .contains(&"added".to_owned())
        );
        assert!(stage_inverse(&tag_again, &inverse_copy).is_err());
        let mut changed_source = removed;
        changed_source
            .database
            .entry_mut(entry_id(&one).unwrap())
            .unwrap()
            .set_protected(fields::PASSWORD, "changed synthetic payload");
        charge(&mut changed_source);
        assert!(matches!(
            stage_inverse(&changed_source, &redo_copy),
            Err(CoreError::Conflict)
        ));
    }

    #[test]
    fn structural_batch_copy_redo_uses_slots_captured_before_any_sibling_removal() {
        let doc = fixture();
        let one = entry(&doc, "one");
        let two = entry(&doc, "two");
        let left = group(&doc, "left");
        let (copied, undo) = forward(
            &doc,
            M::Batch {
                operations: &[M::CopyEntry { id: &one }, M::CopyEntry { id: &two }],
            },
        );
        let copied_order = order(&copied, &left);
        let fresh: Vec<_> = copied
            .database
            .iter_all_entries()
            .filter(|entry| doc.database.entry(entry.id()).is_none())
            .map(|entry| entry.id())
            .collect();
        assert!(fresh.len() == 2);
        let (removed, redo) = inverse(&copied, &undo);
        assert!(order(&removed, &left) == order(&doc, &left));
        let (restored, next) = inverse(&removed, &redo);
        assert!(order(&restored, &left) == copied_order);
        for id in fresh {
            assert!(
                restored.database.entry(id).is_some()
                    && !restored.database.deleted_objects.contains_key(&id.uuid())
            );
        }
        let (again, _) = inverse(&restored, &next);
        assert!(order(&again, &left) == order(&doc, &left));
    }

    #[test]
    fn structural_create_rename_undo_redo_and_changed_group_or_tombstone_are_fenced() {
        let doc = fixture();
        let (created, undo_create) = forward(
            &doc,
            M::CreateGroup {
                parent: None,
                name: "created group",
            },
        );
        let id = group(&created, "created group");
        let (renamed, undo_rename) = forward(
            &created,
            M::RenameGroup {
                id: &id,
                name: "later name",
                tags: Some(&["new".into()]),
            },
        );
        let (name_back, _) = inverse(&renamed, &undo_rename);
        let (removed, redo_create) = inverse(&name_back, &undo_create);
        assert!(removed.database.group(group_id(&id).unwrap()).is_none());
        let (restored, next) = inverse(&removed, &redo_create);
        assert!(
            restored
                .database
                .group(group_id(&id).unwrap())
                .unwrap()
                .name
                == "created group"
        );
        assert!(
            !restored
                .database
                .deleted_objects
                .contains_key(&group_id(&id).unwrap().uuid())
        );
        let mut occupied = restored;
        occupied
            .database
            .group_mut(group_id(&id).unwrap())
            .unwrap()
            .add_entry()
            .set_unprotected(fields::TITLE, "later child");
        charge(&mut occupied);
        assert!(matches!(
            stage_inverse(&occupied, &next),
            Err(CoreError::Conflict)
        ));
        let mut wrong_tombstone = removed;
        wrong_tombstone
            .database
            .deleted_objects
            .insert(group_id(&id).unwrap().uuid(), None);
        assert!(matches!(
            stage_inverse(&wrong_tombstone, &redo_create),
            Err(CoreError::Conflict)
        ));
    }

    #[test]
    fn structural_witness_conflict_cycle_and_composite_failure_do_not_change_original() {
        let doc = fixture();
        let left = group(&doc, "left");
        let right = group(&doc, "right");
        let child = group(&doc, "child");
        let id = entry(&doc, "one");
        let (moved, undo) = forward(
            &doc,
            M::MoveEntry {
                id: &id,
                group: &right,
            },
        );
        let mut corrupted = undo.clone();
        corrupted.inverse[0].parents[0].entry_order_digest[0] ^= 1;
        assert!(matches!(
            stage_inverse(&moved, &corrupted),
            Err(CoreError::Conflict)
        ));
        let mut cycle = forward(
            &doc,
            M::MoveGroup {
                id: &child,
                parent: &right,
            },
        )
        .1;
        if let Atom::Place { target, .. } = &mut cycle.inverse[0].atoms[0] {
            target.parent = child.clone();
        }
        let moved_child = forward(
            &doc,
            M::MoveGroup {
                id: &child,
                parent: &right,
            },
        )
        .0;
        let unchanged = moved_child.database.clone();
        assert!(stage_inverse(&moved_child, &cycle).is_err());
        assert!(moved_child.database == unchanged);
        let (tagged, undo_tags) = forward(
            &moved,
            M::AddTags {
                id: &id,
                tags: &["new".into()],
            },
        );
        let composite = StructuralReceipt {
            kind: StructuralActionKind::Batch,
            affected: 2,
            inverse: vec![undo_tags.inverse[0].clone(), undo.inverse[0].clone()],
        };
        let (both_back, redo) = inverse(&tagged, &composite);
        assert!(order(&both_back, &left) == order(&doc, &left));
        let (both_again, _) = inverse(&both_back, &redo);
        assert!(order(&both_again, &right) == order(&tagged, &right));
        assert!(
            both_again
                .database
                .entry(entry_id(&id).unwrap())
                .unwrap()
                .tags
                == tagged.database.entry(entry_id(&id).unwrap()).unwrap().tags
        );
    }

    #[test]
    fn structural_oversize_receipt_preflight_and_nonreversible_barrier_are_explicit() {
        let doc = fixture();
        let id = entry(&doc, "one");
        let original = doc.database.clone();
        let huge: Vec<String> = (0..64)
            .map(|i| format!("{i}{}", "x".repeat(4096)))
            .collect();
        assert!(matches!(
            stage_recorded(
                &doc,
                M::AddTags {
                    id: &id,
                    tags: &huge
                }
            ),
            Err(CoreError::ResourceLimit)
        ));
        assert!(doc.database == original);
        let edit = vault_domain::VaultMetadataEdit {
            name: Some("metadata barrier"),
            history_max_items: None,
            history_max_size: None,
            recycle_bin_enabled: None,
            confirm_history_pruning: false,
        };
        let staged = stage_recorded(&doc, M::EditMetadata { edit, revision: 0 }).unwrap();
        assert!(staged.receipt.is_none());
    }
}
