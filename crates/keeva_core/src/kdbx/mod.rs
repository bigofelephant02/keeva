//! KDBX 4.0/4.1 读取。安全边界：文件与密码长度上限、仅 4.0/4.1、
//! 外层头与 KDF 参数预检（不运行 KDF）、解压载荷与附件总量上限、单文件串行解码。
//! preflight.rs / payload.rs 自 legacy/crates/vault_kdbx 原样迁入（仅替换错误类型）。

mod keyfile;
pub(crate) use keyfile::{GeneratedKeyFile, MAX_KEYFILE_BYTES};
mod payload;
mod preflight;
pub(crate) mod writer;

use std::sync::Mutex;

use keepass::{
    Database, DatabaseKey,
    config::{DatabaseVersion, KdfConfig},
    db::{DatabaseOpenError, Kdbx4ReadLimits, Kdbx4SaveLimits},
};

/// 加密文件大小上限，与 legacy 相同。
pub const MAX_DATABASE_BYTES: usize = 32 * 1024 * 1024;
/// 主密码 UTF-8 字节上限，与 legacy input_policy 相同。
pub const MAX_PASSWORD_BYTES: usize = 4096;

/// 单次解析（XML 模型 + 附件）的内存上限，与 legacy parse_budget::IMAGE_BYTES 相同。
/// 当前只保留一个已解锁会话，`DECODE_GATE` 串行限制解码。
/// 草稿与附件另有限额。本上限不计量进程常驻内存。
/// TODO：扩展至多会话前，补全局常驻模型预算并复核并发解析。
pub(crate) const MAX_PARSE_BYTES: usize = 768 * 1024 * 1024;

pub(crate) const DEFAULT_HISTORY_MAX_ITEMS: isize = 10;
pub(crate) const DEFAULT_HISTORY_MAX_SIZE: isize = 6 * 1024 * 1024;

/// 新建库默认 KDF：Argon2id 64 MiB、3 轮、2 线程（KeePassXC 默认量级）。
/// 读取预检同样接受该参数，见 preflight.rs。
pub fn default_kdf() -> KdfConfig {
    KdfConfig::Argon2id {
        iterations: 3,
        memory: 64 * 1024 * 1024,
        parallelism: 2,
        version: argon2::Version::Version13,
    }
}

/// 新建失败的分类。
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum CreateError {
    EmptyPassword,
    PasswordTooLong,
    /// 序列化或加密失败。
    Encode,
}

/// 新建空库（KDBX 4.1），返回加密字节。调用方负责写盘并读回校验（§2.1）。
pub fn create(name: &str, password: &str) -> Result<Vec<u8>, CreateError> {
    create_with_keyfile(name, password, None).map(|(bytes, _)| bytes)
}

pub(crate) fn create_with_keyfile(
    name: &str,
    password: &str,
    canonical: Option<&str>,
) -> Result<(Vec<u8>, Kdbx4TransformedKey), CreateError> {
    create_keyed(name, password, canonical, default_kdf())
}

#[cfg(test)]
fn create_with(
    name: &str,
    password: &str,
    canonical: Option<&str>,
    kdf: KdfConfig,
) -> Result<Vec<u8>, CreateError> {
    create_keyed(name, password, canonical, kdf).map(|(bytes, _)| bytes)
}

/// 新建空库并返回加密字节与本次 KDF 结果，供调用方读回校验时复用，避免第二次 KDF。
fn create_keyed(
    name: &str,
    password: &str,
    canonical: Option<&str>,
    kdf: KdfConfig,
) -> Result<(Vec<u8>, Kdbx4TransformedKey), CreateError> {
    if password.is_empty() {
        return Err(CreateError::EmptyPassword);
    }
    if password.len() > MAX_PASSWORD_BYTES {
        return Err(CreateError::PasswordTooLong);
    }
    let name = normalized_name(name).ok_or(CreateError::Encode)?;
    let mut database = Database::new();
    database.config.version = DatabaseVersion::KDB4(1);
    database.config.kdf_config = kdf;
    database.meta.database_name = Some(name.to_owned());
    database.meta.history_max_items = Some(DEFAULT_HISTORY_MAX_ITEMS);
    database.meta.history_max_size = Some(DEFAULT_HISTORY_MAX_SIZE);
    let key = add_keyfile(DatabaseKey::new().with_password(password), canonical)
        .map_err(|_| CreateError::Encode)?;
    let mut out = vec![];
    let _permit = DECODE_GATE.lock().unwrap_or_else(|e| e.into_inner());
    let kdf_key = database
        .save_kdbx4_limited_with_key(
            &mut out,
            key,
            Kdbx4SaveLimits {
                conversion_bytes: MAX_PARSE_BYTES,
                xml_bytes: payload::MAX_XML_BYTES,
                payload_bytes: payload::MAX_PAYLOAD_BYTES,
                compressed_bytes: MAX_DATABASE_BYTES,
            },
        )
        .map_err(|_| CreateError::Encode)?;
    Ok((out, kdf_key))
}

#[allow(dead_code)] // Consumed by transfer::kdbx_transfer::export_kdbx4 until session wiring lands.
pub(crate) fn save_kdbx4_limited_bytes(
    database: &Database,
    digest: &[u8; 32],
    canonical_keyfile: Option<&str>,
    conversion_bytes: usize,
) -> Result<zeroize::Zeroizing<Vec<u8>>, writer::WriteError> {
    struct BoundedExportBuffer(zeroize::Zeroizing<Vec<u8>>);

    impl std::io::Write for BoundedExportBuffer {
        fn write(&mut self, bytes: &[u8]) -> std::io::Result<usize> {
            let required = self.0.len().saturating_add(bytes.len());
            if required > MAX_DATABASE_BYTES {
                return Err(std::io::ErrorKind::FileTooLarge.into());
            }
            if required > self.0.capacity() {
                let capacity = required
                    .max(self.0.capacity().saturating_mul(2))
                    .clamp(4096, MAX_DATABASE_BYTES);
                let additional = capacity - self.0.len();
                self.0
                    .try_reserve_exact(additional)
                    .map_err(|_| std::io::ErrorKind::FileTooLarge)?;
            }
            self.0.extend_from_slice(bytes);
            Ok(bytes.len())
        }

        fn flush(&mut self) -> std::io::Result<()> {
            Ok(())
        }
    }

    let key = key_with_factors(digest, canonical_keyfile).map_err(writer::WriteError::Read)?;
    let mut out = BoundedExportBuffer(zeroize::Zeroizing::new(Vec::new()));
    let _permit = DECODE_GATE.lock().unwrap_or_else(|e| e.into_inner());
    database
        .save_kdbx4_limited_with_key(
            &mut out,
            key,
            Kdbx4SaveLimits {
                conversion_bytes,
                xml_bytes: payload::MAX_XML_BYTES,
                payload_bytes: payload::MAX_PAYLOAD_BYTES,
                compressed_bytes: MAX_DATABASE_BYTES,
            },
        )
        .map_err(|error| match error {
            keepass::db::DatabaseSaveError::ResourceLimit => writer::WriteError::ResourceLimit,
            keepass::db::DatabaseSaveError::UnsupportedVersion(_) => {
                writer::WriteError::Restricted(writer::WriteRestriction::UnsupportedModel)
            }
            _ => writer::WriteError::Encode,
        })?;
    Ok(out.0)
}

pub(crate) fn normalized_name(name: &str) -> Option<&str> {
    let name = name.trim();
    (!name.is_empty() && name.len() <= 4096 && !name.chars().any(char::is_control)).then_some(name)
}

/// 串行运行 KDF 与解码，限制峰值内存。
static DECODE_GATE: Mutex<()> = Mutex::new(());

/// 读取失败的分类。不携带文件内容、密码或内部细节。
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum ReadError {
    /// 文件超过 [`MAX_DATABASE_BYTES`]。
    TooLarge,
    /// 密码超过 [`MAX_PASSWORD_BYTES`]。
    PasswordTooLong,
    /// 不是 KDBX 文件。
    NotKdbx,
    /// KDBX，但不是 4.0/4.1。
    UnsupportedVersion,
    /// KDF 参数、解压体积、附件或 XML 规模超过上限。
    ResourceLimit,
    /// 头部认证失败。KDBX 无法区分密码错误与文件被篡改，UI 文案须同时说明两者。
    WrongPassword,
    /// 密钥文件结构无效或校验值不匹配。
    InvalidKeyFile,
    /// 结构损坏或被截断。
    Corrupted,
}

/// 迁入模块使用的内部错误，对外映射为 [`ReadError`]。
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub(crate) enum CoreError {
    InvalidDatabase,
    ResourceLimit,
    UnsupportedFormat,
}

impl From<CoreError> for ReadError {
    fn from(error: CoreError) -> Self {
        match error {
            CoreError::InvalidDatabase => ReadError::Corrupted,
            CoreError::ResourceLimit => ReadError::ResourceLimit,
            CoreError::UnsupportedFormat => ReadError::UnsupportedVersion,
        }
    }
}

/// 用主密码解密并解析 KDBX 4.0/4.1。先做全部廉价检查，再运行 KDF。
pub fn read(encrypted: &[u8], password: &str) -> Result<Database, ReadError> {
    if encrypted.len() > MAX_DATABASE_BYTES {
        return Err(ReadError::TooLarge);
    }
    if password.len() > MAX_PASSWORD_BYTES {
        return Err(ReadError::PasswordTooLong);
    }
    read_with_key(encrypted, DatabaseKey::new().with_password(password))
}

#[cfg(test)]
fn read_with_factors(
    encrypted: &[u8],
    digest: &[u8; 32],
    keyfile: Option<&[u8]>,
) -> Result<Database, ReadError> {
    let canonical = keyfile.map(canonical_keyfile).transpose()?;
    read_with_canonical_factors(encrypted, digest, canonical.as_deref().map(String::as_str))
}

pub(crate) fn canonical_keyfile(input: &[u8]) -> Result<zeroize::Zeroizing<String>, ReadError> {
    keyfile::canonical(input).map_err(|_| ReadError::InvalidKeyFile)
}

pub(crate) use keepass::db::Kdbx4TransformedKey;

#[cfg(test)]
pub(crate) fn read_with_canonical_factors(
    encrypted: &[u8],
    digest: &[u8; 32],
    keyfile: Option<&str>,
) -> Result<Database, ReadError> {
    read_with_canonical_factors_cached(encrypted, digest, keyfile, None).map(|(db, _)| db)
}

/// Parses KDBX 4.0/4.1 reusing a cached KDF output when provided. Callers holding a resident
/// unlocked `Database` should migrate to [`read_with_canonical_factors_cached_within_budget`]
/// so the resident model is charged against [`MAX_PARSE_BYTES`].
pub(crate) fn read_with_canonical_factors_cached(
    encrypted: &[u8],
    digest: &[u8; 32],
    keyfile: Option<&str>,
    cached: Option<&Kdbx4TransformedKey>,
) -> Result<(Database, Kdbx4TransformedKey), ReadError> {
    read_with_canonical_factors_cached_within_budget(encrypted, digest, keyfile, cached, 0)
}

/// Parses KDBX 4.0/4.1 while charging `resident_charge` (from any coexisting unlocked
/// `Database`) against [`MAX_PARSE_BYTES`].
pub(crate) fn read_with_canonical_factors_cached_within_budget(
    encrypted: &[u8],
    digest: &[u8; 32],
    keyfile: Option<&str>,
    cached: Option<&Kdbx4TransformedKey>,
    resident_charge: usize,
) -> Result<(Database, Kdbx4TransformedKey), ReadError> {
    if encrypted.len() > MAX_DATABASE_BYTES {
        return Err(ReadError::TooLarge);
    }
    let parse_budget = MAX_PARSE_BYTES
        .checked_sub(resident_charge)
        .ok_or(ReadError::ResourceLimit)?;
    read_with_key_cached_within_budget(
        encrypted,
        key_with_factors(digest, keyfile)?,
        cached,
        parse_budget,
    )
}

fn key_with_factors(digest: &[u8; 32], keyfile: Option<&str>) -> Result<DatabaseKey, ReadError> {
    add_keyfile(DatabaseKey::new().with_password_digest(*digest), keyfile)
}

fn add_keyfile(mut key: DatabaseKey, keyfile: Option<&str>) -> Result<DatabaseKey, ReadError> {
    if let Some(canonical) = keyfile {
        key = key
            .with_keyfile(&mut canonical.as_bytes())
            .map_err(|_| ReadError::InvalidKeyFile)?;
    }
    Ok(key)
}

fn read_with_key(encrypted: &[u8], key: DatabaseKey) -> Result<Database, ReadError> {
    read_with_key_cached(encrypted, key, None).map(|(db, _)| db)
}

fn read_with_key_cached(
    encrypted: &[u8],
    key: DatabaseKey,
    cached: Option<&Kdbx4TransformedKey>,
) -> Result<(Database, Kdbx4TransformedKey), ReadError> {
    read_with_key_cached_within_budget(encrypted, key, cached, MAX_PARSE_BYTES)
}

fn read_with_key_cached_within_budget(
    encrypted: &[u8],
    key: DatabaseKey,
    cached: Option<&Kdbx4TransformedKey>,
    parse_budget: usize,
) -> Result<(Database, Kdbx4TransformedKey), ReadError> {
    let (database, kdf_key) = read_with_audit_cached(
        encrypted,
        key,
        |data| {
            if payload::assess(data, false)?.charge > parse_budget {
                return Err(CoreError::ResourceLimit);
            }
            Ok(())
        },
        cached,
    )?;
    if database
        .heap_allocation_charge()
        .is_none_or(|charge| charge > parse_budget)
    {
        return Err(ReadError::ResourceLimit);
    }
    Ok((database, kdf_key))
}

pub(super) fn read_with_audit_cached(
    encrypted: &[u8],
    key: DatabaseKey,
    validate_payload: impl Fn(&[u8]) -> Result<(), CoreError>,
    cached: Option<&Kdbx4TransformedKey>,
) -> Result<(Database, Kdbx4TransformedKey), ReadError> {
    check_version(encrypted)?;
    preflight::check(encrypted)?;

    // () 不含状态，中毒后继续使用是安全的。
    let _permit = DECODE_GATE.lock().unwrap_or_else(|e| e.into_inner());
    let validate = |data: &[u8]| validate_payload(data).map_err(to_open_error);
    let limits = Kdbx4ReadLimits {
        payload_bytes: payload::MAX_PAYLOAD_BYTES,
        binary_bytes: payload::MAX_BINARY_BYTES,
        validate_payload: &validate,
    };
    Database::parse_kdbx4_limited_cached(encrypted, key, &limits, cached).map_err(from_open_error)
}

/// 密钥派生函数类型（解锁中提示「正在计算密钥（Argon2id）」）。
#[derive(Debug, Clone, Copy, PartialEq, Eq, serde::Serialize, serde::Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum KdfKind {
    AesKdf,
    Argon2d,
    Argon2id,
}

/// 从外层头读取 KDF 类型，不解密。
pub fn inspect_kdf(bytes: &[u8]) -> Result<KdfKind, ReadError> {
    check_version(bytes)?;
    preflight::inspect_kind(bytes).map_err(Into::into)
}

/// 只检查格式头（不解密），返回 KDBX 4 的次版本号（0 或 1）。
pub fn inspect_header(bytes: &[u8]) -> Result<u16, ReadError> {
    if bytes.len() < 12 {
        return Err(ReadError::NotKdbx);
    }
    match Database::get_version(&mut &bytes[..]).map_err(from_open_error)? {
        DatabaseVersion::KDB4(minor @ (0 | 1)) => Ok(minor),
        _ => Err(ReadError::UnsupportedVersion),
    }
}

fn check_version(encrypted: &[u8]) -> Result<(), ReadError> {
    inspect_header(encrypted).map(|_| ())
}

fn to_open_error(error: CoreError) -> DatabaseOpenError {
    match error {
        CoreError::ResourceLimit => DatabaseOpenError::ResourceLimit,
        CoreError::UnsupportedFormat => DatabaseOpenError::UnsupportedVersion,
        CoreError::InvalidDatabase => DatabaseOpenError::Io(std::io::ErrorKind::InvalidData.into()),
    }
}

fn from_open_error(error: DatabaseOpenError) -> ReadError {
    match error {
        DatabaseOpenError::ResourceLimit => ReadError::ResourceLimit,
        DatabaseOpenError::Key(_) => ReadError::WrongPassword,
        DatabaseOpenError::UnsupportedVersion => ReadError::UnsupportedVersion,
        DatabaseOpenError::VersionParse(_) => ReadError::NotKdbx,
        _ => ReadError::Corrupted,
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    use keepass::config::KdfConfig;

    const PASSWORD: &str = "synthetic-fixture-only";

    #[test]
    fn create_round_trips_with_name_and_rejects_empty_password() {
        let cheap = KdfConfig::Aes { rounds: 10 };
        let bytes = create_with("Synthetic", PASSWORD, None, cheap.clone()).unwrap();
        assert_eq!(inspect_header(&bytes), Ok(1));
        let db = read(&bytes, PASSWORD).unwrap();
        assert_eq!(db.meta.database_name.as_deref(), Some("Synthetic"));
        assert_eq!(read(&bytes, "other").err(), Some(ReadError::WrongPassword));
        assert_eq!(
            create_with("Synthetic", "", None, cheap).err(),
            Some(CreateError::EmptyPassword)
        );
    }

    #[test]
    fn creation_validates_trimmed_names_and_sets_history_defaults() {
        let cheap = KdfConfig::Aes { rounds: 10 };
        for invalid in [" \t ", "a\nb", &"界".repeat(1366)] {
            assert!(create_with(invalid, PASSWORD, None, cheap.clone()).is_err());
        }
        let bytes = create_with("  Synthetic  ", PASSWORD, None, cheap).unwrap();
        let db = read(&bytes, PASSWORD).unwrap();
        assert_eq!(db.meta.database_name.as_deref(), Some("Synthetic"));
        assert_eq!(db.meta.history_max_items, Some(10));
        assert_eq!(db.meta.history_max_size, Some(6 * 1024 * 1024));
    }

    #[test]
    fn generated_keyfile_is_a_required_separate_factor_in_the_encoded_vault() {
        use sha2::{Digest, Sha256};
        use zeroize::Zeroizing;

        let key = GeneratedKeyFile::generate().unwrap();
        let other = GeneratedKeyFile::generate().unwrap();
        assert!(key.xml != other.xml);
        assert!(key.canonical != other.canonical);
        let encrypted = create_with(
            "Synthetic",
            PASSWORD,
            Some(&key.canonical),
            KdfConfig::Aes { rounds: 10 },
        )
        .unwrap();
        assert_eq!(inspect_header(&encrypted), Ok(1));
        let digest = Zeroizing::new(Sha256::digest(PASSWORD).into());
        assert!(read_with_factors(&encrypted, &digest, Some(&key.xml)).is_ok());
        assert_eq!(
            read_with_factors(&encrypted, &digest, Some(&other.xml)).err(),
            Some(ReadError::WrongPassword)
        );
        assert_eq!(
            read(&encrypted, PASSWORD).err(),
            Some(ReadError::WrongPassword)
        );
        let from_xml = DatabaseKey::new()
            .with_password(PASSWORD)
            .with_keyfile(&mut key.xml.as_slice())
            .unwrap();
        assert!(Database::open(&mut encrypted.as_slice(), from_xml).is_ok());
    }

    /// 默认 KDF 必须通过自己的读取预检，否则新建的库打不开。
    #[test]
    fn default_kdf_passes_read_preflight() {
        let bytes = create("Synthetic", PASSWORD).unwrap();
        assert!(read(&bytes, PASSWORD).is_ok());
    }

    /// 合成库：一个条目，低成本 KDF（AES 10 轮），只用于测试。
    fn fixture() -> Vec<u8> {
        let mut database = Database::new();
        database.config.kdf_config = KdfConfig::Aes { rounds: 10 };
        {
            let mut root = database.root_mut();
            let mut entry = root.add_entry();
            entry.set_unprotected(keepass::db::fields::TITLE, "Synthetic mail");
            entry.set_protected(keepass::db::fields::PASSWORD, "SYNTHETIC_SENTINEL");
        }
        let mut encrypted = vec![];
        database
            .save(&mut encrypted, DatabaseKey::new().with_password(PASSWORD))
            .unwrap();
        encrypted
    }

    /// 在外层头的 KDF 字典里找到 AES 轮数 `R`（UInt64），改成给定值。
    fn with_aes_rounds(mut bytes: Vec<u8>, rounds: u64) -> Vec<u8> {
        let marker = [0x05, 1, 0, 0, 0, b'R', 8, 0, 0, 0];
        let at = bytes
            .windows(marker.len())
            .position(|w| w == marker)
            .expect("AES rounds field")
            + marker.len();
        bytes[at..at + 8].copy_from_slice(&rounds.to_le_bytes());
        bytes
    }

    #[test]
    fn all_five_key_file_forms_unlock_the_same_compound_database() {
        use base64::{Engine, engine::general_purpose::STANDARD};
        use sha2::{Digest, Sha256};

        let arbitrary = b"synthetic binary key material for the format fixture";
        let raw = Sha256::digest(arbitrary);
        let encoded = hex::encode(raw);
        let checksum = hex::encode(&Sha256::digest(raw)[..4]);
        let xml = |version, data, attr| {
            format!(
                "<KeyFile><Meta><Version>{version}</Version></Meta><Key><Data{attr}>{data}</Data></Key></KeyFile>"
            )
        };
        let files = [
            arbitrary.to_vec(),
            raw.to_vec(),
            encoded.as_bytes().to_vec(),
            xml("1.0", STANDARD.encode(raw), String::new()).into_bytes(),
            xml("2.0", encoded, format!(" Hash=\"{checksum}\"")).into_bytes(),
        ];
        let mut database = Database::new();
        database.config.kdf_config = KdfConfig::Aes { rounds: 10 };
        let key = DatabaseKey::new()
            .with_password(PASSWORD)
            .with_keyfile(&mut arbitrary.as_slice())
            .unwrap();
        let mut encrypted = Vec::new();
        database.save(&mut encrypted, key).unwrap();
        let password_digest = Sha256::digest(PASSWORD.as_bytes()).into();
        for file in files {
            assert!(read_with_factors(&encrypted, &password_digest, Some(&file)).is_ok());
        }
        assert_eq!(
            read_with_factors(&encrypted, &password_digest, None).err(),
            Some(ReadError::WrongPassword)
        );
    }

    #[test]
    fn non_keyfile_xml_prefixes_use_binary_fallback() {
        use sha2::{Digest, Sha256};

        for arbitrary in [
            b"<?xml version='1.0' encoding='iso-8859-1'?><document/>".as_slice(),
            b"<?sample data?><document/>",
            b"<!-- comment --> synthetic binary material",
            b"<!DOCTYPE document><document/>",
        ] {
            let digest: [u8; 32] = Sha256::digest(arbitrary).into();
            let normalized = canonical_keyfile(arbitrary).unwrap();
            assert_eq!(normalized.as_str(), hex::encode(digest));
        }
        for malformed in [
            b"<?xml version='1.0' encoding='iso-8859-1'?><KeyFile/>".as_slice(),
            b"<?sample data?><KeyFile/>",
            b"<!DOCTYPE KeyFile><KeyFile/>",
            b"<KeyFile",
        ] {
            assert_eq!(
                canonical_keyfile(malformed).err(),
                Some(ReadError::InvalidKeyFile)
            );
        }
    }

    #[test]
    fn oversized_keyfile_xml_is_attributed_to_the_keyfile() {
        let bytes = format!("<KeyFile>{}</KeyFile>", " ".repeat(70_000));
        assert_eq!(
            read_with_factors(&fixture(), &[0; 32], Some(bytes.as_bytes())).err(),
            Some(ReadError::InvalidKeyFile)
        );
    }

    #[test]
    fn corrupted_keyfile_checksum_is_reported_before_unlock() {
        use sha2::{Digest, Sha256};

        let keyfile = format!(
            "<KeyFile><Meta><Version>2.0</Version></Meta><Key><Data Hash=\"00000000\">{}</Data></Key></KeyFile>",
            "ab".repeat(32),
        );
        let digest = Sha256::digest(PASSWORD.as_bytes()).into();
        let result = read_with_factors(&fixture(), &digest, Some(keyfile.as_bytes()));
        assert_eq!(result.err(), Some(ReadError::InvalidKeyFile));
    }

    #[test]
    fn correct_password_reads_entries() {
        let database = read(&fixture(), PASSWORD).unwrap();
        assert_eq!(database.iter_all_entries().count(), 1);
    }

    #[test]
    fn wrong_password_is_reported_as_wrong_password() {
        assert_eq!(
            read(&fixture(), "wrong-synthetic").err(),
            Some(ReadError::WrongPassword)
        );
    }

    #[test]
    fn size_and_password_limits_are_checked_first() {
        let huge = vec![0u8; MAX_DATABASE_BYTES + 1];
        assert_eq!(read(&huge, PASSWORD).err(), Some(ReadError::TooLarge));
        let long = "x".repeat(MAX_PASSWORD_BYTES + 1);
        assert_eq!(
            read(&fixture(), &long).err(),
            Some(ReadError::PasswordTooLong)
        );
    }

    #[test]
    fn non_kdbx_input_is_not_kdbx() {
        assert_eq!(read(b"short", PASSWORD).err(), Some(ReadError::NotKdbx));
        assert_eq!(
            read(b"this is plainly not a keepass file", PASSWORD).err(),
            Some(ReadError::NotKdbx)
        );
    }

    #[test]
    fn kdbx_3_1_is_unsupported() {
        let mut bytes = fixture();
        // 字节 8..12：次版本号 u16 LE，主版本号 u16 LE。
        bytes[8..12].copy_from_slice(&[1, 0, 3, 0]);
        assert_eq!(
            read(&bytes, PASSWORD).err(),
            Some(ReadError::UnsupportedVersion)
        );
    }

    #[test]
    fn kdf_inspection_checks_the_signature_and_version() {
        let mut bytes = fixture();
        assert_eq!(inspect_kdf(&bytes), Ok(KdfKind::AesKdf));
        assert_eq!(inspect_kdf(&bytes[..10]), Err(ReadError::NotKdbx));
        bytes[8..12].copy_from_slice(&[2, 0, 4, 0]);
        assert_eq!(inspect_kdf(&bytes), Err(ReadError::UnsupportedVersion));
        bytes[0] ^= 1;
        assert_eq!(inspect_kdf(&bytes), Err(ReadError::NotKdbx));
    }

    #[test]
    fn zero_aes_rounds_are_rejected_without_running_kdf() {
        let bytes = with_aes_rounds(fixture(), 0);
        assert_eq!(inspect_kdf(&bytes), Err(ReadError::Corrupted));
        assert_eq!(read(&bytes, PASSWORD).err(), Some(ReadError::Corrupted));
    }

    #[test]
    fn excessive_kdf_is_rejected_without_running_it() {
        let bytes = with_aes_rounds(fixture(), u64::MAX);
        assert_eq!(read(&bytes, PASSWORD).err(), Some(ReadError::ResourceLimit));
    }

    #[test]
    fn truncated_file_is_corrupted() {
        let bytes = fixture();
        let cut = &bytes[..bytes.len() / 2];
        assert_eq!(read(cut, PASSWORD).err(), Some(ReadError::Corrupted));
    }

    #[test]
    fn resident_charge_bounds_read_within_max_parse_bytes() {
        use sha2::{Digest, Sha256};

        let bytes = fixture();
        let digest: [u8; 32] = Sha256::digest(PASSWORD.as_bytes()).into();
        assert_eq!(
            read_with_canonical_factors_cached_within_budget(
                &bytes,
                &digest,
                None,
                None,
                MAX_PARSE_BYTES - 1024,
            )
            .err(),
            Some(ReadError::ResourceLimit)
        );
        let (db, _) = read_with_canonical_factors_cached_within_budget(
            &bytes,
            &digest,
            None,
            None,
            MAX_PARSE_BYTES - 256 * 1024,
        )
        .expect("small synthetic fixture must fit remaining MAX_PARSE_BYTES budget");
        assert_eq!(db.iter_all_entries().count(), 1);
    }
}
