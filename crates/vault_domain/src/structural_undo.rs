//! Bounded, transport-independent inverse recipes. Never contains entry secrets,
//! attachments, decoded documents, whole-vault snapshots or vendor objects.
use crate::CoreError;

pub const MAX_STRUCTURAL_RECEIPT_BYTES: usize = 512 * 1024;
pub const MAX_STRUCTURAL_RECEIPT_STEPS: usize = 256;
pub const MAX_STRUCTURAL_RECEIPT_ATOMS: usize = 4096;
pub const MAX_STRUCTURAL_RECEIPT_AFFECTED: u32 = 4096;
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum StructuralActionKind {
    EntryMove,
    EntryTags,
    EntryTrash,
    EntryRestore,
    EntryCopy,
    GroupCreate,
    GroupRename,
    GroupMove,
    GroupTrash,
    GroupRestore,
    Batch,
}
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum StructuralNodeKind {
    Entry,
    Group,
}
#[derive(Clone)]
pub struct StructuralPlacement {
    pub kind: StructuralNodeKind,
    pub id: String,
    pub parent: String,
    /// Preserve the original destination when an inverse puts a node back in the bin.
    pub recycle_previous_parent: Option<String>,
    /// Original entity-kind sibling index, excluding the effective recycle bin.
    /// Batch application detaches all affected nodes before ascending insertion.
    pub slot: u32,
}
#[derive(Clone)]
pub struct StructuralParentWitness {
    pub parent: String,
    /// Remaining order excludes every placement/created target and recycle bin.
    pub entry_order_digest: [u8; 32],
    pub group_order_digest: [u8; 32],
}
#[derive(Clone)]
pub struct StructuralTagInsertion {
    pub tag: String,
    pub index: u32,
}
#[derive(Clone)]
pub enum StructuralInverseAtom {
    Place {
        expected: StructuralPlacement,
        target: StructuralPlacement,
    },
    Tags {
        id: String,
        expected: [u8; 32],
        remove: Vec<String>,
        insert: Vec<StructuralTagInsertion>,
    },
    GroupMetadata {
        id: String,
        expected: [u8; 32],
        name: String,
        tags: Vec<String>,
    },
    /// Payload excludes history/audit timestamps; includes the exact current
    /// copyable fields, protection, custom metadata, binary bytes and icon fallback.
    RemoveCreatedEntry {
        id: String,
        source: String,
        payload: [u8; 32],
    },
    RestoreCreatedEntry {
        id: String,
        source: String,
        placement: StructuralPlacement,
        payload: [u8; 32],
        owned_tombstone: Option<i64>,
    },
    RemoveCreatedGroup {
        id: String,
        payload: [u8; 32],
    },
    RestoreCreatedGroup {
        id: String,
        placement: StructuralPlacement,
        name: String,
        tags: Vec<String>,
        owned_tombstone: Option<i64>,
    },
}
#[derive(Clone)]
pub struct StructuralInverse {
    pub atoms: Vec<StructuralInverseAtom>,
    pub parents: Vec<StructuralParentWitness>,
}
#[derive(Clone)]
pub struct StructuralReceipt {
    pub kind: StructuralActionKind,
    pub affected: u32,
    /// Ordered inverse steps; a composite save reverses accepted-command order.
    pub inverse: Vec<StructuralInverse>,
}
impl StructuralReceipt {
    /// Account actual owned capacities; adapters must preflight before growing
    /// receipt collections. Core rechecks before accepting a candidate.
    pub fn retained_bytes(&self) -> Result<usize, CoreError> {
        fn add(total: &mut usize, n: usize) -> Result<(), CoreError> {
            *total = total.checked_add(n).ok_or(CoreError::ResourceLimit)?;
            if *total > MAX_STRUCTURAL_RECEIPT_BYTES {
                return Err(CoreError::ResourceLimit);
            }
            Ok(())
        }
        fn placement(total: &mut usize, p: &StructuralPlacement) -> Result<(), CoreError> {
            add(total, p.id.capacity())?;
            add(total, p.parent.capacity())?;
            add(
                total,
                p.recycle_previous_parent
                    .as_ref()
                    .map_or(0, String::capacity),
            )
        }
        fn strings(total: &mut usize, values: &Vec<String>) -> Result<(), CoreError> {
            add(
                total,
                values
                    .capacity()
                    .checked_mul(std::mem::size_of::<String>())
                    .ok_or(CoreError::ResourceLimit)?,
            )?;
            for value in values {
                add(total, value.capacity())?;
            }
            Ok(())
        }
        if self.affected == 0
            || self.affected > MAX_STRUCTURAL_RECEIPT_AFFECTED
            || self.inverse.is_empty()
            || self.inverse.len() > MAX_STRUCTURAL_RECEIPT_STEPS
        {
            return Err(CoreError::InvalidArgument);
        }
        let mut total = std::mem::size_of::<Self>();
        add(
            &mut total,
            self.inverse
                .capacity()
                .checked_mul(std::mem::size_of::<StructuralInverse>())
                .ok_or(CoreError::ResourceLimit)?,
        )?;
        let mut atoms = 0usize;
        for step in &self.inverse {
            atoms = atoms
                .checked_add(step.atoms.len())
                .ok_or(CoreError::ResourceLimit)?;
            if step.atoms.is_empty() || atoms > MAX_STRUCTURAL_RECEIPT_ATOMS {
                return Err(CoreError::ResourceLimit);
            }
            add(
                &mut total,
                step.atoms
                    .capacity()
                    .checked_mul(std::mem::size_of::<StructuralInverseAtom>())
                    .ok_or(CoreError::ResourceLimit)?,
            )?;
            add(
                &mut total,
                step.parents
                    .capacity()
                    .checked_mul(std::mem::size_of::<StructuralParentWitness>())
                    .ok_or(CoreError::ResourceLimit)?,
            )?;
            for parent in &step.parents {
                add(&mut total, parent.parent.capacity())?;
            }
            for atom in &step.atoms {
                match atom {
                    StructuralInverseAtom::Place { expected, target } => {
                        placement(&mut total, expected)?;
                        placement(&mut total, target)?;
                    }
                    StructuralInverseAtom::Tags {
                        id, remove, insert, ..
                    } => {
                        add(&mut total, id.capacity())?;
                        strings(&mut total, remove)?;
                        add(
                            &mut total,
                            insert
                                .capacity()
                                .checked_mul(std::mem::size_of::<StructuralTagInsertion>())
                                .ok_or(CoreError::ResourceLimit)?,
                        )?;
                        for insertion in insert {
                            add(&mut total, insertion.tag.capacity())?;
                        }
                    }
                    StructuralInverseAtom::GroupMetadata { id, name, tags, .. } => {
                        add(&mut total, id.capacity())?;
                        add(&mut total, name.capacity())?;
                        strings(&mut total, tags)?;
                    }
                    StructuralInverseAtom::RemoveCreatedEntry { id, source, .. } => {
                        add(&mut total, id.capacity())?;
                        add(&mut total, source.capacity())?;
                    }
                    StructuralInverseAtom::RestoreCreatedEntry {
                        id,
                        source,
                        placement: p,
                        ..
                    } => {
                        add(&mut total, id.capacity())?;
                        add(&mut total, source.capacity())?;
                        placement(&mut total, p)?;
                    }
                    StructuralInverseAtom::RemoveCreatedGroup { id, .. } => {
                        add(&mut total, id.capacity())?
                    }
                    StructuralInverseAtom::RestoreCreatedGroup {
                        id,
                        placement: p,
                        name,
                        tags,
                        ..
                    } => {
                        add(&mut total, id.capacity())?;
                        placement(&mut total, p)?;
                        add(&mut total, name.capacity())?;
                        strings(&mut total, tags)?;
                    }
                }
            }
        }
        Ok(total)
    }
    pub fn requires_snapshot(&self) -> bool {
        self.inverse
            .iter()
            .flat_map(|step| &step.atoms)
            .any(|atom| {
                matches!(
                    atom,
                    StructuralInverseAtom::RemoveCreatedEntry { .. }
                        | StructuralInverseAtom::RemoveCreatedGroup { .. }
                )
            })
    }
}
