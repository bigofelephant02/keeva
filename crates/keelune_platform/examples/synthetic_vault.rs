//! 生成集成测试用的合成库（低成本 KDF，仅测试 fixture）。
//! 用法：cargo run -p keelune_platform --example synthetic_vault -- <输出路径>

use keepass::db::fields;
use keepass::{Database, DatabaseKey, config::KdfConfig};

fn main() {
    let mut paths = std::env::args_os().skip(1);
    let out = paths.next().expect("output path");
    let mut db = Database::new();
    db.config.kdf_config = KdfConfig::Aes { rounds: 10 };
    {
        let mut root = db.root_mut();
        let mut e = root.add_entry();
        e.set_unprotected(fields::TITLE, "Synthetic mail");
        e.set_unprotected(fields::USERNAME, "synthetic-user");
        e.set_protected(fields::PASSWORD, "SYNTHETIC_SENTINEL");
        let mut g = root.add_group();
        g.name = "Work".into();
        g.add_entry()
            .set_unprotected(fields::TITLE, "Synthetic VPN");
    }
    let credentials = DatabaseKey::new().with_password("synthetic-fixture-only");
    let mut bytes = Vec::new();
    db.save(&mut bytes, credentials.clone()).expect("save");
    std::fs::write(out, &bytes).expect("write");
    if let Some(compound_path) = paths.next() {
        // The first synthetic file also serves as an arbitrary-byte key file.
        let combined = credentials
            .with_keyfile(&mut bytes.as_slice())
            .expect("key file");
        let mut output = std::fs::File::create(compound_path).expect("compound fixture");
        db.save(&mut output, combined)
            .expect("save compound fixture");
    }
}
