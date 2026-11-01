//! Authentication factors are independent of the document's encoding/writer key.
use super::*;
use sha2::{Digest, Sha256};
use vault_application::{AuthenticationOrigin, QuickUnlockMaterial};
use zeroize::Zeroizing;

// No Debug, Clone or serialization. Never retain the original password.
pub(super) struct Material(Zeroizing<[u8; 32]>);
impl QuickUnlockMaterial for Material {
    fn with_bytes(&self, visitor: &mut dyn FnMut(&[u8])) {
        visitor(self.0.as_ref());
    }
}
pub(super) struct Authentication {
    pub(super) origin: AuthenticationOrigin,
    pub(super) material: Option<Material>,
}
impl Default for Authentication {
    fn default() -> Self {
        Self {
            origin: AuthenticationOrigin::OtherCredentials,
            material: None,
        }
    }
}
impl Authentication {
    // This provisional owner must only be attached to a successfully decoded model.
    pub(super) fn primary(credentials: &UnlockCredentials<'_>) -> Result<Self, CoreError> {
        if credentials.keyfile.is_some() {
            return Ok(Self::default());
        }
        let password = credentials.password.ok_or(CoreError::InvalidArgument)?;
        if password.len() > MAX_PASSWORD_BYTES {
            return Err(CoreError::ResourceLimit);
        }
        Ok(Self {
            origin: AuthenticationOrigin::MasterPassword,
            material: Some(Material(Zeroizing::new(
                Sha256::digest(password.as_bytes()).into(),
            ))),
        })
    }
    pub(super) fn quick() -> Self {
        Self {
            origin: AuthenticationOrigin::QuickUnlock,
            material: None,
        }
    }
}
pub(super) fn digest(input: &[u8]) -> Result<Zeroizing<[u8; 32]>, CoreError> {
    let mut digest = Zeroizing::new([0; 32]);
    if input.len() != digest.len() {
        return Err(CoreError::InvalidArgument);
    }
    digest.copy_from_slice(input);
    Ok(digest)
}
pub(super) fn decode_quick(input: &[u8], material: &[u8]) -> Result<KdbxDocument, CoreError> {
    let digest = digest(material)?;
    let mut document = decode_document_with_key(
        input,
        || Ok(DatabaseKey::new().with_password_digest(*digest)),
        resident::shared(),
        parse_budget::shared(),
        work_budget::shared(),
        || {},
        || {},
    )?;
    document.authentication = Authentication::quick();
    Ok(document)
}

#[cfg(test)]
mod tests {
    use super::*;
    fn fixture(password: &str, version: DatabaseVersion) -> Vec<u8> {
        let mut db = Database::new();
        db.config.version = version;
        // Explicit synthetic fixture only; production decoding always uses file KDF.
        db.config.kdf_config = keepass::config::KdfConfig::Aes { rounds: 10 };
        db.root_mut()
            .add_entry()
            .set_unprotected(fields::TITLE, "synthetic-entry");
        let mut bytes = Vec::new();
        db.save(&mut bytes, DatabaseKey::new().with_password(password))
            .unwrap();
        bytes
    }
    #[test]
    fn authenticated_material_is_one_shot_and_never_grants_readonly_write() {
        for password in ["synthetic-quick-only", ""] {
            let bytes = fixture(password, DatabaseVersion::KDB4(1));
            let mut primary = KdbxCodec.unlock(&bytes, password).unwrap();
            assert!(primary.authentication_origin() == AuthenticationOrigin::MasterPassword);
            #[cfg(feature = "local-write")]
            assert!(!primary.supports_recovery_save());
            let material = primary.take_quick_unlock_material().unwrap();
            assert!(primary.take_quick_unlock_material().is_none());
            material.with_bytes(&mut |digest| {
                let mut quick = KdbxCodec
                    .unlock_with_password_digest(&bytes, digest)
                    .unwrap();
                assert!(quick.authentication_origin() == AuthenticationOrigin::QuickUnlock);
                assert!(quick.take_quick_unlock_material().is_none());
                #[cfg(feature = "local-write")]
                assert!(!quick.supports_recovery_save());
                assert!(quick.format_restrictions() == primary.format_restrictions());
            });
            assert!(KdbxCodec.unlock(&bytes, "wrong-synthetic").is_err());
            assert!(
                KdbxCodec
                    .unlock_with_password_digest(&bytes, &[0; 32])
                    .is_err()
            );
            assert!(
                KdbxCodec
                    .unlock_with_password_digest(&bytes, &[0; 31])
                    .is_err()
            );
        }
    }
    #[cfg(feature = "local-write")]
    #[test]
    fn staged_models_cannot_reenroll_old_or_quick_authentication() {
        let bytes = fixture("synthetic-stage-primary", DatabaseVersion::KDB4(1));
        let mut primary = EditableKdbxCodec
            .unlock(&bytes, "synthetic-stage-primary")
            .unwrap();
        assert!(primary.authentication_origin() == AuthenticationOrigin::MasterPassword);
        let material = primary.take_quick_unlock_material().unwrap();
        material.with_bytes(&mut |digest| {
            let quick = EditableKdbxCodec
                .unlock_with_password_digest(&bytes, digest)
                .unwrap();
            for document in [&primary, &quick] {
                let id = document.page(0, 1).unwrap().1[0].id.clone();
                let mut edited = document
                    .stage_edit(
                        &id,
                        &[vault_domain::FieldEdit {
                            name: fields::TITLE.to_owned(),
                            value: "synthetic-renamed".to_owned(),
                            protected: None,
                            remove: false,
                        }],
                    )
                    .unwrap();
                assert!(
                    edited.document.authentication_origin()
                        == AuthenticationOrigin::OtherCredentials
                );
                assert!(edited.document.take_quick_unlock_material().is_none());
                let mut changed = document
                    .stage_credentials(UnlockCredentials {
                        password: Some("synthetic-stage-next"),
                        keyfile: None,
                    })
                    .unwrap();
                assert!(
                    changed.document.authentication_origin()
                        == AuthenticationOrigin::OtherCredentials
                );
                assert!(changed.document.take_quick_unlock_material().is_none());
                assert!(
                    KdbxCodec
                        .unlock_with_password_digest(&changed.encrypted, digest)
                        .is_err()
                );
                assert!(
                    KdbxCodec
                        .unlock(&changed.encrypted, "synthetic-stage-next")
                        .is_ok()
                );
            }
        });
    }
    #[cfg(feature = "local-write")]
    #[test]
    fn quick_editable_uses_same_format_gate_and_independent_encoding_key() {
        let bytes = fixture("synthetic-edit-quick", DatabaseVersion::KDB4(1));
        let mut reader = KdbxCodec.unlock(&bytes, "synthetic-edit-quick").unwrap();
        let material = reader.take_quick_unlock_material().unwrap();
        material.with_bytes(&mut |digest| {
            let mut editable = EditableKdbxCodec
                .unlock_with_password_digest(&bytes, digest)
                .unwrap();
            assert!(editable.authentication_origin() == AuthenticationOrigin::QuickUnlock);
            assert!(editable.take_quick_unlock_material().is_none());
            assert!(editable.supports_recovery_save());
            let encoded = editable.encode_session().unwrap();
            assert!(KdbxCodec.unlock(&encoded, "synthetic-edit-quick").is_ok());
            // Header dispatch only: mutation invalidates authentication and is
            // not evidence of an authenticated 4.0 read or successful upgrade.
            let mut old = bytes.clone();
            old[8..10].copy_from_slice(&0u16.to_le_bytes());
            assert!(matches!(
                EditableKdbxCodec.unlock_with_password_digest(&old, digest),
                Err(CoreError::UnsupportedFormat)
            ));
        });
    }
}
