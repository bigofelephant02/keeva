use std::fs::File;
use std::io::Read;

use keelune_core::{FileError, FileIdentity, save};
use keelune_platform::{ConditionalFilePlatform, FakePlatform, Platform};

const TARGET: &str = "/synthetic/document.kdbx";
const ORIGINAL: &str = "original-reference";
const ORIGINAL_BYTES: &[u8] = b"synthetic source";
const CANDIDATE_BYTES: &[u8] = b"synthetic candidate";

fn fixture() -> (FakePlatform, save::FileVersion) {
    let mut platform = FakePlatform::default();
    let identity = FileIdentity {
        scope: "fixture".into(),
        value: "original-object".into(),
    };
    platform.references.insert(ORIGINAL.into(), TARGET.into());
    platform
        .files
        .insert(TARGET.into(), ORIGINAL_BYTES.to_vec());
    platform.identities.insert(TARGET.into(), identity.clone());
    let original = save::FileVersion::observed(identity, ORIGINAL_BYTES);
    (platform, original)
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
    let (mut platform, original) = fixture();
    let staged = platform.stage_sibling(ORIGINAL, CANDIDATE_BYTES).unwrap();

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
    let (mut platform, original) = fixture();
    let staged = platform.stage_sibling(ORIGINAL, CANDIDATE_BYTES).unwrap();
    let candidate = save::FileVersion::observed(staged.identity.clone(), CANDIDATE_BYTES);

    // An ordinary file reference can follow the old object after replacement.
    let moved = "/synthetic/moved-original.kdbx";
    platform.files.insert(moved.into(), ORIGINAL_BYTES.to_vec());
    platform
        .identities
        .insert(moved.into(), original.identity.clone());
    platform.references.insert(ORIGINAL.into(), moved.into());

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
        read(&mut platform, ORIGINAL),
        Ok((original.identity.clone(), ORIGINAL_BYTES.to_vec()))
    );

    platform.discard_prepared(&staged);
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
    let (mut platform, original) = fixture();
    let staged = platform.stage_sibling(ORIGINAL, CANDIDATE_BYTES).unwrap();
    let candidate = save::FileVersion::observed(staged.identity.clone(), CANDIDATE_BYTES);
    let (slot, _) = platform.resolve_reference(&staged.reference).unwrap();
    let replacement_bytes = b"synthetic unrelated object";
    platform
        .files
        .insert(slot.clone(), replacement_bytes.to_vec());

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
        .insert(slot.clone(), replacement_identity.clone());
    let replacement_reference = "unrelated-reference";
    platform
        .references
        .insert(replacement_reference.into(), slot);
    platform.discard_prepared(&staged);
    platform.discard_prepared(&staged);

    assert_eq!(platform.prepared_file_count(), 0);
    assert_eq!(
        read(&mut platform, &staged.reference),
        Err(FileError::NotFound)
    );
    assert_eq!(
        read(&mut platform, replacement_reference),
        Ok((replacement_identity, replacement_bytes.to_vec()))
    );
    assert_eq!(
        read(&mut platform, &staged.location_reference),
        Ok((original.identity, ORIGINAL_BYTES.to_vec()))
    );
}
