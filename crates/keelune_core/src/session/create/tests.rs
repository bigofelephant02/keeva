use super::phases::same_destination;
use super::*;
use crate::session::tests::PASSWORD;
use keelune_platform::{CreatedFile, Effect, FileIdentity, FileRead, Outcome, SaveGrant};

fn grant(
    token: &str,
    display_name: Option<&str>,
    directory: Option<&str>,
    destination_identity: Option<FileIdentity>,
) -> SaveGrant {
    SaveGrant {
        token: token.into(),
        display_name: display_name.map(str::to_owned),
        directory: directory.map(str::to_owned),
        destination_identity,
    }
}

#[test]
fn same_destination_matches_identical_opaque_destination_identity_with_different_names_and_dirs() {
    let shared_identity = FileIdentity {
        scope: "synthetic-scope".into(),
        value: "opaque-target-1".into(),
    };
    let first = grant(
        "grant-1",
        Some("Alpha.keyx"),
        Some("/synthetic/dir-one"),
        Some(shared_identity.clone()),
    );
    let second = grant(
        "grant-2",
        Some("Beta.kdbx"),
        Some("/synthetic/dir-two"),
        Some(shared_identity),
    );
    assert!(same_destination(&first, &second));
}

#[test]
fn same_destination_distinguishes_different_opaque_identities_even_with_matching_labels() {
    let first = grant(
        "grant-1",
        Some("Same.keyx"),
        Some("/synthetic/shared"),
        Some(FileIdentity {
            scope: "synthetic-scope".into(),
            value: "opaque-target-1".into(),
        }),
    );
    let second = grant(
        "grant-2",
        Some("same.keyx"),
        Some("/synthetic/shared"),
        Some(FileIdentity {
            scope: "synthetic-scope".into(),
            value: "opaque-target-2".into(),
        }),
    );
    assert!(!same_destination(&first, &second));
}

#[test]
fn same_destination_falls_back_to_labels_and_token_when_identity_is_not_both_present() {
    let one_identity = grant(
        "grant-1",
        Some("Same.keyx"),
        Some("/synthetic/dir"),
        Some(FileIdentity {
            scope: "synthetic-scope".into(),
            value: "opaque-target-1".into(),
        }),
    );
    let none_matching_label = grant("grant-2", Some("SAME.KEYX"), Some("/synthetic/dir"), None);
    let none_different_dir = grant("grant-3", Some("Same.keyx"), Some("/synthetic/other"), None);
    let empty_dir_a = grant("grant-4", Some("Same.keyx"), Some(""), None);
    let empty_dir_b = grant("grant-5", Some("Same.keyx"), Some(""), None);
    let reused_token = grant(
        "grant-1",
        Some("Other.kdbx"),
        Some("/synthetic/other"),
        None,
    );
    let missing_name_a = grant("grant-6", None, Some("/synthetic/dir"), None);
    let missing_name_b = grant("grant-7", None, Some("/synthetic/dir"), None);

    assert!(same_destination(&one_identity, &none_matching_label));
    assert!(!same_destination(&one_identity, &none_different_dir));
    assert!(!same_destination(&empty_dir_a, &empty_dir_b));
    assert!(same_destination(&one_identity, &reused_token));
    assert!(!same_destination(&missing_name_a, &missing_name_b));
}

#[test]
fn validate_create_vault_input_enforces_name_password_and_confirmation_rules() {
    assert_eq!(
        validate_create_vault_input("", PASSWORD, PASSWORD),
        Err(CreateValidationError::EmptyName)
    );
    assert_eq!(
        validate_create_vault_input("   \t\n ", PASSWORD, PASSWORD),
        Err(CreateValidationError::EmptyName)
    );
    assert_eq!(
        validate_create_vault_input("Vault", "", ""),
        Err(CreateValidationError::EmptyPassword)
    );
    assert_eq!(
        validate_create_vault_input("Vault", "", "different"),
        Err(CreateValidationError::EmptyPassword)
    );

    let max_pw = "a".repeat(crate::MAX_PASSWORD_BYTES);
    assert_eq!(
        validate_create_vault_input("Vault", &max_pw, &max_pw),
        Ok(())
    );
    let over_max_pw = "a".repeat(crate::MAX_PASSWORD_BYTES + 1);
    assert_eq!(
        validate_create_vault_input("Vault", &over_max_pw, &over_max_pw),
        Err(CreateValidationError::PasswordTooLong)
    );
    let utf8_over_max = "é".repeat(crate::MAX_PASSWORD_BYTES / 2 + 1);
    assert_eq!(
        validate_create_vault_input("Vault", &utf8_over_max, &utf8_over_max),
        Err(CreateValidationError::PasswordTooLong)
    );
    assert_eq!(validate_create_vault_input("Vault", "   ", "   "), Ok(()));
    assert_eq!(
        validate_create_vault_input("Vault", PASSWORD, "synthetic-mismatch"),
        Err(CreateValidationError::PasswordConfirmationMismatch)
    );
    assert_eq!(
        validate_create_vault_input("Vault", PASSWORD, &format!("{PASSWORD} ")),
        Err(CreateValidationError::PasswordConfirmationMismatch)
    );
    assert_eq!(
        validate_create_vault_input("  Synthetic Vault  ", PASSWORD, PASSWORD),
        Ok(())
    );
}

#[test]
fn create_vault_validated_rejects_invalid_input_without_mutating_state_and_preserves_kdbx_name_limits()
 {
    let dir = tempfile::tempdir().unwrap();
    let core = Core::new();
    core.start(dir.path().to_owned());

    assert_eq!(
        core.create_vault_validated("   ", PASSWORD, PASSWORD, false, CreateDestination::Local,),
        Err(CreateValidationError::EmptyName)
    );
    assert!(core.with(|state| state.creation.is_none()));

    // Control characters and >4096-byte names are still enforced by kdbx::normalized_name on create.
    let bad_control = core
        .create_vault_validated(
            "Bad\u{0000}Name",
            PASSWORD,
            PASSWORD,
            false,
            CreateDestination::Local,
        )
        .expect("validation delegates control-character checks to creation");
    assert!(bad_control.events.contains(&Event::CreateFailed {
        error: OpenError::Io,
        key_file: None,
    }));
    assert!(core.with(|state| state.creation.is_none()));

    let long_name = "n".repeat(4097);
    let too_long = core
        .create_vault_validated(
            &long_name,
            PASSWORD,
            PASSWORD,
            false,
            CreateDestination::Local,
        )
        .expect("validation delegates 4096-byte limit to creation");
    assert!(too_long.events.contains(&Event::CreateFailed {
        error: OpenError::Io,
        key_file: None,
    }));
}

#[test]
fn create_vault_validated_normalizes_whitespace_remote_folder_and_starts_local_creation() {
    let dir = tempfile::tempdir().unwrap();
    let core = Core::new();
    core.start(dir.path().to_owned());

    let local_reply = core
        .create_vault_validated(
            "  Synthetic  ",
            PASSWORD,
            PASSWORD,
            false,
            CreateDestination::Local,
        )
        .expect("valid local creation starts");
    assert!(matches!(
        local_reply.effects.as_slice(),
        [Effect::PickSaveFile { suggested_name, .. }] if suggested_name == "Synthetic.kdbx"
    ));
    let _ = core.lock();

    // Missing connection ID still delegates after normalizing whitespace folder to '/'.
    let remote_reply = core
        .create_vault_validated(
            "Synthetic",
            PASSWORD,
            PASSWORD,
            false,
            CreateDestination::Remote {
                connection_id: "missing-connection".into(),
                folder_path: "   \t ".into(),
            },
        )
        .expect("valid input delegates to create_vault_at");
    assert!(remote_reply.events.contains(&Event::CreateFailed {
        error: OpenError::NotFound,
        key_file: None,
    }));
}

#[test]
fn verify_vault_phase_retains_references_and_cleans_up_when_locked_before_verification() {
    let dir = tempfile::tempdir().unwrap();
    let core = Core::new();
    core.start(dir.path().to_owned());

    let pick_reply = core.create_vault("Synthetic", PASSWORD, false);
    let [
        Effect::PickSaveFile {
            token: pick_token, ..
        },
    ] = pick_reply.effects.as_slice()
    else {
        panic!("expected save picker");
    };
    let write_reply = core.report(
        Outcome::SaveFilePicked {
            token: *pick_token,
            result: Ok(Some(grant(
                "grant-1",
                Some("Synthetic.kdbx"),
                Some("/syn"),
                None,
            ))),
        },
        0,
    );
    let [
        Effect::WriteNewFile {
            token: write_token,
            bytes,
            ..
        },
    ] = write_reply.effects.as_slice()
    else {
        panic!("expected exclusive write");
    };
    assert!(core.claim_effect(*write_token));
    let written_bytes = bytes.clone();
    let read_reply = core.report(
        Outcome::NewFileWritten {
            token: *write_token,
            result: Ok(CreatedFile {
                reference: "vault-ref-1".into(),
                display_name: Some("Synthetic.kdbx".into()),
                directory: Some("/syn".into()),
                identity: Some(FileIdentity {
                    scope: "test".into(),
                    value: "vault-1".into(),
                }),
            }),
        },
        0,
    );
    let [
        Effect::ReadFile {
            token: read_token, ..
        },
    ] = read_reply.effects.as_slice()
    else {
        panic!("expected readback");
    };

    // Simulate lock occurring after readback starts; lock must release the created vault reference.
    let lock_reply = core.lock();
    assert!(lock_reply.effects.contains(&Effect::ReleaseReference {
        reference: "vault-ref-1".into(),
    }));
    let late_read = core.report(
        Outcome::FileRead {
            token: *read_token,
            result: Ok(FileRead {
                bytes: written_bytes.clone(),
                identity: Some(FileIdentity {
                    scope: "test".into(),
                    value: "vault-1".into(),
                }),
                writable: Some(true),
            }),
        },
        0,
    );
    assert!(late_read.events.is_empty());
    assert!(
        core.with(|state| state.creation.is_none() && state.tokens.owner(*read_token).is_none())
    );
}

#[test]
fn advance_creation_verify_phase_retains_references_under_state_and_revokes_on_lock() {
    let dir = tempfile::tempdir().unwrap();
    let core = Core::new();
    core.start(dir.path().to_owned());

    let pick_reply = core.create_vault("Synthetic", PASSWORD, false);
    let [
        Effect::PickSaveFile {
            token: pick_token, ..
        },
    ] = pick_reply.effects.as_slice()
    else {
        panic!("expected save picker");
    };
    let write_reply = core.report(
        Outcome::SaveFilePicked {
            token: *pick_token,
            result: Ok(Some(grant(
                "grant-2",
                Some("Synthetic.kdbx"),
                Some("/syn"),
                None,
            ))),
        },
        0,
    );
    let [
        Effect::WriteNewFile {
            token: write_token,
            bytes,
            ..
        },
    ] = write_reply.effects.as_slice()
    else {
        panic!("expected exclusive write");
    };
    assert!(core.claim_effect(*write_token));
    let written_bytes = bytes.clone();
    let read_reply = core.report(
        Outcome::NewFileWritten {
            token: *write_token,
            result: Ok(CreatedFile {
                reference: "vault-ref-2".into(),
                display_name: Some("Synthetic.kdbx".into()),
                directory: Some("/syn".into()),
                identity: Some(FileIdentity {
                    scope: "test".into(),
                    value: "vault-2".into(),
                }),
            }),
        },
        0,
    );
    let [
        Effect::ReadFile {
            token: read_token, ..
        },
    ] = read_reply.effects.as_slice()
    else {
        panic!("expected readback");
    };

    let verify = core
        .with(|state| {
            let mut reply = Reply::default();
            core.advance_creation(
                state,
                Outcome::FileRead {
                    token: *read_token,
                    result: Ok(FileRead {
                        bytes: written_bytes,
                        identity: Some(FileIdentity {
                            scope: "test".into(),
                            value: "vault-2".into(),
                        }),
                        writable: Some(true),
                    }),
                },
                None,
                &mut reply,
            )
        })
        .expect("readback should transition to VerifyVault")
        .1;

    assert!(core.with(|state| {
        state.tokens.owner(verify.token) == Some(TokenOwner::Create)
            && state.creation_retains("vault-ref-2")
            && state
                .creation
                .as_ref()
                .is_some_and(|create| matches!(create.phase, Phase::VerifyVault { .. }))
    }));

    // Revoking during out-of-lock verification removes the token and leaves reference cleanup to the caller.
    let revoked_refs = core.with(|state| {
        let mut reply = Reply::default();
        let refs = state.revoke_creation(&mut reply);
        assert!(reply.effects.is_empty());
        assert!(state.tokens.owner(verify.token).is_none());
        assert!(state.creation.is_none());
        refs
    });
    assert!(revoked_refs.is_empty());
}
