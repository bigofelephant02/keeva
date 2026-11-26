//! 生成集成测试用的合成库（低成本 KDF，仅测试 fixture）。
//! 用法：cargo run -p keelune_platform --example synthetic_vault -- <输出路径>

use keepass::db::fields;
use keepass::{Database, DatabaseKey, config::KdfConfig};

fn main() {
    let out = std::env::args().nth(1).expect("output path");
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
    let mut bytes = vec![];
    db.save(
        &mut bytes,
        DatabaseKey::new().with_password("synthetic-fixture-only"),
    )
    .expect("save");
    std::fs::write(&out, bytes).expect("write");
}
