use std::fs::File;
use std::io::Read;

use keelune_core::{FileError, FileIdentity, save};
use keelune_platform::{ConditionalFilePlatform, FakePlatform, Platform};

const TARGET: &str = "/synthetic/document.kdbx";
const OPERATION: &str = "426cb01d-7e65-4141-95a0-52d4cddd0579";
const ORIGINAL_BYTES: &[u8] = b"synthetic source";
const CANDIDATE_BYTES: &[u8] = b"synthetic candidate";

fn fixture() -> (FakePlatform, String, save::FileVersion) {
    let mut platform = FakePlatform::default();
    let identity = FileIdentity {
        scope: "fixture".into(),
        value: "original-object".into(),
    };
    platform
        .files
        .insert(TARGET.into(), ORIGINAL_BYTES.to_vec());
    platform.identities.insert(TARGET.into(), identity.clone());
    platform.next_pick = Some(TARGET.into());
    let reference = platform.pick_open_file(&["kdbx"]).unwrap().reference;
    let original = save::FileVersion::observed(identity, ORIGINAL_BYTES);
    (platform, reference, original)
}

fn read(
    platform: &mut FakePlatform,
    reference: &str,
) -> Result<(FileIdentity, Vec<u8>), FileError> {
    let lease = platform.begin_access(reference)?;
    let opened = platform.open_fd(&lease);
    platform.end_access(&lease);
    let opened = opened?;
    let identity = platform.file_identity(&opened)?.unwrap();
    let mut bytes = Vec::new();
    File::from(opened).read_to_end(&mut bytes).unwrap();
    Ok((identity, bytes))
}

#[test]
fn staged_reference_reads_candidate_while_location_reads_original() {
    let (mut platform, reference, original) = fixture();
    let slot = platform.plan_sibling_stage(&reference, OPERATION).unwrap();
    let other_path = "/synthetic/second.kdbx";
    platform.next_pick = Some(other_path.into());
    let other = platform.pick_open_file(&["kdbx"]).unwrap().reference;
    assert!(platform.plan_sibling_stage(&other, OPERATION).is_err());
    assert_eq!(
        platform.plan_sibling_stage(&reference, OPERATION),
        Ok(slot.clone())
    );
    assert_eq!(platform.files.len(), 1);
    assert_eq!(platform.prepared_file_count(), 0);
    assert_eq!(platform.inspect_sibling_stage(&slot), Ok(None));
    assert_eq!(
        platform.stage_sibling(&reference, CANDIDATE_BYTES),
        Err(FileError::NotFound)
    );
    assert_eq!(
        read(&mut platform, &slot.reference),
        Err(FileError::NotFound)
    );
    let staged = platform
        .stage_sibling(&slot.reference, CANDIDATE_BYTES)
        .unwrap();
    assert_eq!(staged.reference, slot.reference);
    assert_eq!(staged.location_reference, slot.location_reference);
    assert_eq!(
        platform.inspect_sibling_stage(&slot),
        Ok(Some(staged.clone()))
    );
    assert!(
        platform
            .stage_sibling(&slot.reference, b"synthetic different candidate")
            .is_err()
    );

    assert_eq!(
        read(&mut platform, &staged.reference),
        Ok((staged.identity.clone(), CANDIDATE_BYTES.to_vec()))
    );
    assert_eq!(
        read(&mut platform, &staged.location_reference),
        Ok((original.identity, ORIGINAL_BYTES.to_vec()))
    );
}

#[test]
fn publication_consumes_the_stage_and_location_survives_the_replaced_object() {
    let (mut platform, original_reference, original) = fixture();

    // An ordinary file reference can follow the old object after replacement.
    let moved = "/synthetic/moved-original.kdbx";
    platform.files.insert(moved.into(), ORIGINAL_BYTES.to_vec());
    platform
        .identities
        .insert(moved.into(), original.identity.clone());
    platform
        .references
        .insert(original_reference.clone(), moved.into());
    let slot = platform
        .plan_sibling_stage(&original_reference, OPERATION)
        .unwrap();
    assert_eq!(
        platform
            .resolve_reference(&slot.location_reference)
            .unwrap()
            .0,
        TARGET
    );
    let staged = platform
        .stage_sibling(&slot.reference, CANDIDATE_BYTES)
        .unwrap();
    let candidate = save::FileVersion::observed(staged.identity.clone(), CANDIDATE_BYTES);

    let result = platform.publish_file_if_unchanged(
        &staged.location_reference,
        &original,
        &staged,
        &candidate.digest,
    );
    let save::Publication::Published { reference } = result else {
        panic!("candidate must become the target");
    };
    assert_eq!(platform.publish_attempt_count(), 1);
    assert_eq!(platform.prepared_file_count(), 0);
    assert_eq!(
        read(&mut platform, &staged.reference),
        Err(FileError::NotFound)
    );
    assert_eq!(
        read(&mut platform, &original_reference),
        Ok((original.identity.clone(), ORIGINAL_BYTES.to_vec()))
    );

    assert_eq!(platform.inspect_sibling_stage(&slot), Ok(None));
    assert_eq!(platform.discard_sibling_stage(&slot), Ok(()));
    assert!(
        platform
            .stage_sibling(&slot.reference, CANDIDATE_BYTES)
            .is_err()
    );
    for location in [&staged.location_reference, &reference] {
        assert_eq!(
            read(&mut platform, location),
            Ok((candidate.identity.clone(), CANDIDATE_BYTES.to_vec()))
        );
    }
    assert_eq!(
        platform.publish_file_if_unchanged(
            &staged.location_reference,
            &original,
            &staged,
            &candidate.digest,
        ),
        save::Publication::NotPublished(FileError::NotFound)
    );
    assert_eq!(platform.publish_attempt_count(), 2);
}

#[test]
fn altered_stage_is_rejected_and_discard_cannot_delete_a_replacement_object() {
    let (mut platform, reference, original) = fixture();
    let slot = platform.plan_sibling_stage(&reference, OPERATION).unwrap();
    let staged = platform
        .stage_sibling(&slot.reference, CANDIDATE_BYTES)
        .unwrap();
    let candidate = save::FileVersion::observed(staged.identity.clone(), CANDIDATE_BYTES);
    let (slot_path, _) = platform.resolve_reference(&staged.reference).unwrap();
    let replacement_bytes = b"synthetic unrelated object";
    platform
        .files
        .insert(slot_path.clone(), replacement_bytes.to_vec());

    assert_eq!(
        platform.publish_file_if_unchanged(
            &staged.location_reference,
            &original,
            &staged,
            &candidate.digest,
        ),
        save::Publication::NotPublished(FileError::Io)
    );

    let replacement_identity = FileIdentity {
        scope: "fixture".into(),
        value: "unrelated-object".into(),
    };
    platform
        .identities
        .insert(slot_path.clone(), replacement_identity.clone());
    let replacement_reference = "unrelated-reference";
    platform
        .references
        .insert(replacement_reference.into(), slot_path.clone());
    assert!(platform.inspect_sibling_stage(&slot).is_err());
    assert!(platform.discard_sibling_stage(&slot).is_err());
    assert_eq!(
        read(&mut platform, replacement_reference),
        Ok((replacement_identity, replacement_bytes.to_vec()))
    );
    assert_eq!(
        read(&mut platform, &staged.location_reference),
        Ok((original.identity, ORIGINAL_BYTES.to_vec()))
    );

    platform.files.remove(&slot_path); // The competing writer removes its own file.
    assert_eq!(platform.inspect_sibling_stage(&slot), Ok(None));
    assert_eq!(platform.discard_sibling_stage(&slot), Ok(()));
    assert_eq!(platform.discard_sibling_stage(&slot), Ok(()));
    assert_eq!(platform.prepared_file_count(), 0);
}

#[test]
fn occupied_unwritten_slot_is_never_overwritten_or_discarded() {
    let (mut platform, reference, _) = fixture();
    let slot = platform.plan_sibling_stage(&reference, OPERATION).unwrap();
    let (slot_path, _) = platform.resolve_reference(&slot.reference).unwrap();
    platform
        .files
        .insert(slot_path.clone(), b"external bytes".to_vec());
    assert!(
        platform
            .stage_sibling(&slot.reference, CANDIDATE_BYTES)
            .is_err()
    );
    assert!(platform.inspect_sibling_stage(&slot).is_err());
    assert!(platform.discard_sibling_stage(&slot).is_err());
    assert_eq!(platform.files[&slot_path], b"external bytes");

    platform.files.remove(&slot_path);
    let staged = platform
        .stage_sibling(&slot.reference, CANDIDATE_BYTES)
        .unwrap();
    let mut other = slot.clone();
    other.location_reference = reference;
    assert!(platform.discard_sibling_stage(&other).is_err());
    assert_eq!(platform.inspect_sibling_stage(&slot), Ok(Some(staged)));
    assert_eq!(platform.discard_sibling_stage(&slot), Ok(()));
    assert_eq!(platform.inspect_sibling_stage(&slot), Ok(None));
    assert_eq!(platform.discard_sibling_stage(&slot), Ok(()));
    assert_eq!(platform.files.len(), 1);
}
