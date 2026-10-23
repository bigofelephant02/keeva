//! Internal synthetic resource fixtures. Never bundled with the product.
use keepass::{
    Database, DatabaseKey,
    config::{CompressionConfig, DatabaseConfig, KdfConfig},
    db::{Value, fields},
};
use std::{error::Error, fs::OpenOptions};

fn main() -> Result<(), Box<dyn Error>> {
    let destination = std::env::args_os()
        .nth(1)
        .ok_or("expected new synthetic destination")?;
    let mode = std::env::args()
        .nth(2)
        .ok_or("expected synthetic resource case")?;
    let mut database = Database::new();
    // These cheap settings exist only in this explicitly gated development tool.
    database.config.kdf_config = KdfConfig::Aes { rounds: 10 };
    let mut entries = 2;
    match mode.as_str() {
        "small" => (),
        "nodes" => entries = 3000,
        "text" => entries = 22,
        "binary" => database.config.compression_config = CompressionConfig::None,
        "aes-limit" => database.config.kdf_config = KdfConfig::Aes { rounds: 10_000_000 },
        "argon-memory" | "argon-work" => {
            let KdfConfig::Argon2 { version, .. } = DatabaseConfig::default().kdf_config else {
                return Err("unexpected pinned synthetic default".into());
            };
            database.config.kdf_config = if mode == "argon-memory" {
                KdfConfig::Argon2id {
                    memory: 256 * 1024 * 1024,
                    iterations: 1,
                    parallelism: 8,
                    version,
                }
            } else {
                KdfConfig::Argon2 {
                    memory: 256 * 1024 * 1024,
                    iterations: 32,
                    parallelism: 8,
                    version,
                }
            };
        }
        _ => return Err("unknown synthetic resource case".into()),
    }
    for _ in 0..entries {
        let mut root = database.root_mut();
        let mut entry = root.add_entry();
        entry.set_unprotected(fields::TITLE, "Synthetic resource entry");
        entry.set_protected(fields::PASSWORD, "fixture-only");
        if mode == "text" {
            entry.set_unprotected("SyntheticText", "x".repeat(1024 * 1024 - 1024));
        }
    }
    if mode == "binary" {
        let id = database
            .iter_all_entries()
            .next()
            .ok_or("missing synthetic entry")?
            .id();
        database
            .entry_mut(id)
            .ok_or("missing synthetic entry")?
            .add_attachment(
                "synthetic.bin",
                Value::protected(vec![7; 16 * 1024 * 1024 - 1024]),
            );
    }
    let mut file = OpenOptions::new()
        .write(true)
        .create_new(true)
        .open(destination)?;
    database.save(&mut file, DatabaseKey::new().with_password("fixture-only"))?;
    let kdf = match &database.config.kdf_config {
        KdfConfig::Aes { rounds } => serde_json::json!({"algorithm": "aes", "rounds": rounds}),
        KdfConfig::Argon2 {
            memory,
            iterations,
            parallelism,
            ..
        } => serde_json::json!({
            "algorithm": "argon2d", "memory_bytes": memory, "iterations": iterations, "lanes": parallelism
        }),
        KdfConfig::Argon2id {
            memory,
            iterations,
            parallelism,
            ..
        } => serde_json::json!({
            "algorithm": "argon2id", "memory_bytes": memory, "iterations": iterations, "lanes": parallelism
        }),
        _ => return Err("unexpected synthetic KDF".into()),
    };
    println!(
        "{}",
        serde_json::json!({"synthetic": true, "case": mode, "entries": entries, "kdf": kdf})
    );
    Ok(())
}
