use std::io::Write;

use byteorder::{LittleEndian, WriteBytesExt};
use zeroize::Zeroizing;

use crate::{
    crypt,
    db::{Database, DatabaseSaveError, Value},
    format::{
        hmac_block_stream,
        io::WriteLengthTaggedExt,
        kdbx4::{
            KDBX4InnerHeader, KDBX4OuterHeader, HEADER_COMPRESSION_ID, HEADER_ENCRYPTION_IV, HEADER_END,
            HEADER_KDF_PARAMS, HEADER_MASTER_SEED, HEADER_MASTER_SEED_SIZE, HEADER_OUTER_ENCRYPTION_ID,
            INNER_HEADER_BINARY_ATTACHMENTS, INNER_HEADER_END, INNER_HEADER_RANDOM_STREAM_ID,
            INNER_HEADER_RANDOM_STREAM_KEY,
        },
        variant_dictionary::VariantDictionary,
    },
    key::DatabaseKey,
};

use super::HEADER_PUBLIC_CUSTOM_DATA;

/// Dump a KeePass database using the key elements
pub fn dump_kdbx4(
    db: &Database,
    db_key: &DatabaseKey,
    writer: &mut dyn Write,
) -> Result<(), DatabaseSaveError> {
    dump_kdbx4_limited_with_key(db, db_key, writer, None).map(|_| ())
}

pub(crate) fn dump_kdbx4_limited_with_key(
    db: &Database,
    db_key: &DatabaseKey,
    writer: &mut dyn Write,
    limits: Option<crate::db::Kdbx4SaveLimits>,
) -> Result<super::Kdbx4TransformedKey, DatabaseSaveError> {
    db.validate_kdbx4_write_version()?;

    // generate encryption keys and seeds on the fly when saving
    let mut master_seed = vec![0; HEADER_MASTER_SEED_SIZE];
    getrandom::fill(&mut master_seed)?;

    let mut outer_iv = vec![0; db.config.outer_cipher_config.get_iv_size()];
    getrandom::fill(&mut outer_iv)?;

    let mut inner_random_stream_key = Zeroizing::new(vec![0; db.config.inner_cipher_config.get_key_size()]);
    getrandom::fill(&mut inner_random_stream_key)?;

    let (kdf, kdf_seed) = db.config.kdf_config.get_kdf_and_seed()?;
    let kdf_seed_saved = kdf_seed.clone();

    #[cfg(feature = "challenge_response")]
    let db_key = db_key.clone().perform_challenge(&kdf_seed)?;

    // dump the outer header - need to buffer so that SHA256 can be computed
    let mut header_data = Vec::new();

    db.config.version.dump(&mut header_data)?;

    KDBX4OuterHeader {
        outer_cipher_config: db.config.outer_cipher_config.clone(),
        compression_config: db.config.compression_config.clone(),
        master_seed: master_seed.clone(),
        outer_iv: outer_iv.clone(),
        kdf_config: db.config.kdf_config.clone(),
        kdf_seed,
        public_custom_data: db.config.public_custom_data.clone(),
    }
    .dump(&mut header_data)?;

    let header_sha256 = crypt::calculate_sha256(&[&header_data]);

    // write out header and header hash
    writer.write_all(&header_data)?;
    writer.write_all(&*header_sha256)?;

    // derive master key from composite key, transform_seed, transform_rounds and master_seed
    let key_elements = db_key.get_key_elements()?;
    let key_elements_refs: Vec<&[u8]> = key_elements.iter().map(|v| &v[..]).collect();
    let composite_key = crypt::calculate_sha256(&key_elements_refs);
    drop(key_elements_refs);
    drop(key_elements);
    let transformed_key = kdf.transform_key(&composite_key)?;
    let master_key = crypt::calculate_sha256(&[&master_seed, &*transformed_key]);

    // verify credentials
    let hmac_key = crypt::calculate_sha512(&[
        &master_seed,
        &*transformed_key,
        &hmac_block_stream::HMAC_KEY_END,
    ]);
    let header_hmac_key = hmac_block_stream::get_hmac_block_key(u64::MAX, &hmac_key);

    #[allow(clippy::expect_used)] // HMAC key is always correctly sized, so this can't fail
    let header_hmac =
        crypt::calculate_hmac(&[&header_data], &*header_hmac_key).expect("HMAC key always correctly sized");

    writer.write_all(&*header_hmac)?;

    // Initialize inner encryptor from inner header params
    let mut inner_cipher = db
        .config
        .inner_cipher_config
        .get_cipher(&inner_random_stream_key)?;

    // convert database to XML and header attachments
    let mut owned_attachments = Vec::new();
    let (xml, attachments) = match limits {
        Some(limits) => crate::format::xml_db::to_xml_borrowed_limited(db, &mut *inner_cipher, limits.xml_bytes)?,
        None => {
            let (xml, attachments) = crate::format::xml_db::to_xml(db, &mut *inner_cipher)?;
            owned_attachments = attachments;
            (xml, owned_attachments.iter().collect())
        }
    };

    // dump inner header into buffer
    let mut payload = crate::compression::LimitedBuffer::new(
        limits.map_or(usize::MAX, |limits| limits.payload_bytes),
    );
    KDBX4InnerHeader {
        inner_random_stream: db.config.inner_cipher_config.clone(),
        inner_random_stream_key,
    }
    .dump(&attachments, &mut payload)?;

    payload.write_all(&xml)?;
    drop(xml);
    drop(attachments);
    drop(owned_attachments);
    let payload = payload.into_zeroizing();

    let compression = db.config.compression_config.get_compression();
    let payload_compressed = match limits {
        Some(limits) => compression.compress_limited(&payload, limits.compressed_bytes)?,
        None => compression.compress(&payload)?,
    };
    drop(payload);

    let payload_encrypted = db
        .config
        .outer_cipher_config
        .get_cipher(&*master_key, &outer_iv)?
        .encrypt(&payload_compressed)?;
    drop(payload_compressed);

    if limits.is_some() {
        hmac_block_stream::write_hmac_block_stream_to(&payload_encrypted, &hmac_key, writer)?;
    } else {
        let payload_hmac = hmac_block_stream::write_hmac_block_stream(&payload_encrypted, &hmac_key);
        writer.write_all(&payload_hmac)?;
    }

    Ok(super::Kdbx4TransformedKey::new(
        db.config.kdf_config.clone(),
        kdf_seed_saved,
        *composite_key,
        *transformed_key,
    ))
}

impl KDBX4OuterHeader {
    fn dump(&self, writer: &mut dyn Write) -> Result<(), DatabaseSaveError> {
        writer.write_u8(HEADER_OUTER_ENCRYPTION_ID)?;
        writer.write_with_len(&self.outer_cipher_config.dump())?;

        writer.write_u8(HEADER_COMPRESSION_ID)?;
        writer.write_with_len(&self.compression_config.dump())?;

        writer.write_u8(HEADER_ENCRYPTION_IV)?;
        writer.write_with_len(&self.outer_iv)?;

        writer.write_u8(HEADER_MASTER_SEED)?;
        writer.write_with_len(&self.master_seed)?;

        let vd: VariantDictionary = self.kdf_config.to_variant_dictionary(&self.kdf_seed);
        let mut vd_buffer = Vec::new();
        vd.dump(&mut vd_buffer)?;

        writer.write_u8(HEADER_KDF_PARAMS)?;
        writer.write_with_len(&vd_buffer)?;

        if let Some(pcd) = &self.public_custom_data {
            let mut vd_buffer = Vec::new();
            pcd.dump(&mut vd_buffer)?;

            writer.write_u8(HEADER_PUBLIC_CUSTOM_DATA)?;
            writer.write_with_len(&vd_buffer)?;
        }

        writer.write_u8(HEADER_END)?;
        writer.write_with_len(&[0x0d, 0x0a, 0x0d, 0x0a])?;

        Ok(())
    }
}

impl KDBX4InnerHeader {
    fn dump(
        &self,
        header_attachments: &[&Value<Vec<u8>>],
        writer: &mut dyn Write,
    ) -> Result<(), DatabaseSaveError> {
        writer.write_all(&[INNER_HEADER_RANDOM_STREAM_ID])?;
        writer.write_u32::<LittleEndian>(4)?;
        writer.write_u32::<LittleEndian>(self.inner_random_stream.dump())?;

        writer.write_u8(INNER_HEADER_RANDOM_STREAM_KEY)?;
        writer.write_with_len(&self.inner_random_stream_key)?;

        for attachment in header_attachments {
            writer.write_u8(INNER_HEADER_BINARY_ATTACHMENTS)?;
            writer.write_u32::<LittleEndian>((attachment.len() + 1) as u32)?;
            writer.write_u8(if attachment.is_protected() { 0x01 } else { 0x00 })?;
            writer.write_all(attachment.get())?;
        }

        writer.write_u8(INNER_HEADER_END)?;
        writer.write_with_len(&[])?;

        Ok(())
    }
}
