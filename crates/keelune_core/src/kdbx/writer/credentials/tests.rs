use super::*;
use crate::kdbx::writer::{
    key_with_factors,
    tests::{PASSWORD, check_keepassxc, save},
};
use keepass::{
    Database,
    config::KdfConfig,
    db::{Value, fields},
};

const NEW_PASSWORD: &str = "synthetic new candidate password";
const OLD_FILE: [u8; 32] = [17; 32];
const NEW_FILE: [u8; 32] = [29; 32];

#[test]
fn candidate_authenticates_current_factors_and_rotates_full_credentials() {
    for minor in [0, 1] {
        let mut db = Database::new();
        db.config.kdf_config = KdfConfig::Aes { rounds: 10 };
        db.config.version = keepass::config::DatabaseVersion::KDB4(minor);
        let id = {
            let mut root = db.root_mut();
            let mut entry = root.add_entry();
            entry.set_unprotected(fields::TITLE, "synthetic credential test");
            entry.set_protected(fields::PASSWORD, "synthetic protected field");
            entry.add_attachment("example.bin", Value::protected(vec![7, 8, 9]));
            entry.id()
        };
        let old_file = canonical_keyfile(&OLD_FILE).unwrap();
        let digest = Sha256::digest(PASSWORD.as_bytes()).into();
        let old = save(&db, key_with_factors(&digest, Some(&old_file)).unwrap());
        let update = CredentialChange {
            password: NEW_PASSWORD,
            confirmation: NEW_PASSWORD,
            key_file: KeyFileChange::Replace(&NEW_FILE),
        };
        let rejected = prepare_credentials(&old, PASSWORD, Some(&NEW_FILE), update);
        assert_eq!(
            rejected.err(),
            Some(CredentialError::Current(WriteError::Read(
                ReadError::WrongPassword
            )))
        );
        let candidate = prepare_credentials(&old, PASSWORD, Some(&OLD_FILE), update).unwrap();
        let encrypted = candidate.encrypted_bytes();
        let new_digest = Sha256::digest(NEW_PASSWORD.as_bytes()).into();
        let decoded =
            crate::kdbx::read_with_factors(encrypted, &new_digest, Some(&NEW_FILE)).unwrap();
        assert!(decoded.meta.master_key_changed.is_some());
        assert!(decoded.config == db.config);
        let entry = decoded.entry(id).unwrap();
        assert!(entry.fields[fields::PASSWORD].is_protected());
        assert!(
            crate::kdbx::read_with_factors(encrypted, &digest, Some(&OLD_FILE))
                .is_err_and(|error| error == ReadError::WrongPassword)
        );
        assert!(crate::kdbx::read_with_factors(&old, &digest, Some(&OLD_FILE)).is_ok());
        check_keepassxc(
            encrypted,
            NEW_PASSWORD,
            Some(&NEW_FILE),
            "synthetic credential test",
            "example.bin",
            &[7, 8, 9],
        );
    }
}

#[test]
fn optional_key_file_can_be_kept_removed_or_added() {
    let mut db = Database::new();
    db.config.kdf_config = KdfConfig::Aes { rounds: 10 };
    let previous = Sha256::digest(PASSWORD.as_bytes()).into();
    let old = canonical_keyfile(&OLD_FILE).unwrap();
    let source = save(&db, key_with_factors(&previous, Some(&old)).unwrap());
    let change = CredentialChange {
        password: NEW_PASSWORD,
        confirmation: NEW_PASSWORD,
        key_file: KeyFileChange::Keep,
    };
    let retained = prepare_credentials(&source, PASSWORD, Some(&OLD_FILE), change).unwrap();
    let new_digest = Sha256::digest(NEW_PASSWORD.as_bytes()).into();
    assert!(
        crate::kdbx::read_with_factors(retained.encrypted_bytes(), &new_digest, Some(&OLD_FILE))
            .is_ok()
    );
    assert!(crate::kdbx::read(retained.encrypted_bytes(), NEW_PASSWORD).is_err());

    let change = CredentialChange {
        key_file: KeyFileChange::Remove,
        ..change
    };
    let removed = prepare_credentials(&source, PASSWORD, Some(&OLD_FILE), change).unwrap();
    assert!(crate::kdbx::read(removed.encrypted_bytes(), NEW_PASSWORD).is_ok());
    assert!(
        crate::kdbx::read_with_factors(removed.encrypted_bytes(), &new_digest, Some(&OLD_FILE))
            .is_err()
    );
    let change = CredentialChange {
        key_file: KeyFileChange::Replace(&NEW_FILE),
        ..change
    };
    let added = prepare_credentials(removed.encrypted_bytes(), NEW_PASSWORD, None, change).unwrap();
    assert!(
        crate::kdbx::read_with_factors(added.encrypted_bytes(), &new_digest, Some(&NEW_FILE))
            .is_ok()
    );
    assert!(crate::kdbx::read(added.encrypted_bytes(), NEW_PASSWORD).is_err());
}

#[test]
fn invalid_or_oversized_credentials_do_not_create_a_candidate() {
    let mut db = Database::new();
    db.config.kdf_config = KdfConfig::Aes { rounds: 10 };
    let source = save(&db, keepass::DatabaseKey::new().with_password(PASSWORD));
    let change = CredentialChange {
        password: NEW_PASSWORD,
        confirmation: NEW_PASSWORD,
        key_file: KeyFileChange::Keep,
    };
    let long_password = "a".repeat(MAX_PASSWORD_BYTES + 1);
    let large_key_file = vec![0; crate::kdbx::MAX_KEYFILE_BYTES + 1];
    for (change, error) in [
        (
            CredentialChange {
                password: "",
                confirmation: "",
                ..change
            },
            CredentialError::EmptyPassword,
        ),
        (
            CredentialChange {
                password: &long_password,
                confirmation: &long_password,
                ..change
            },
            CredentialError::PasswordTooLong,
        ),
        (
            CredentialChange {
                confirmation: "synthetic mismatched",
                ..change
            },
            CredentialError::ConfirmationMismatch,
        ),
        (
            CredentialChange {
                key_file: KeyFileChange::Replace(&large_key_file),
                ..change
            },
            CredentialError::InvalidReplacementKeyFile,
        ),
        (
            CredentialChange {
                password: PASSWORD,
                confirmation: PASSWORD,
                ..change
            },
            CredentialError::NoChanges,
        ),
    ] {
        assert_eq!(
            prepare_credentials(&source, PASSWORD, None, change).err(),
            Some(error)
        );
    }
    assert!(crate::kdbx::read(&source, PASSWORD).is_ok());
}
