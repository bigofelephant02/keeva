//! 生成集成测试用的合成库（低成本 KDF，仅测试 fixture）。
//! 用法：cargo run -p keelune_platform --example synthetic_vault -- <输出路径>

use keepass::db::{Value, fields};
use keepass::{
    Database, DatabaseKey,
    config::{DatabaseVersion, KdfConfig},
};

fn main() {
    let mut paths = std::env::args_os().skip(1);
    let out = paths.next().expect("output path");
    let mut db = Database::new();
    db.config.version = DatabaseVersion::KDB4(1);
    db.config.kdf_config = KdfConfig::Aes { rounds: 10 };
    let mail = {
        let mut root = db.root_mut();
        root.name = "验收密码库".into();
        let mut e = root.add_entry();
        e.set_unprotected(fields::TITLE, "Synthetic mail");
        e.set_unprotected(fields::USERNAME, "synthetic-user");
        e.set_unprotected(fields::PASSWORD, "SYNTHETIC_SENTINEL");
        e.set_unprotected("otp", "synthetic-seed-only");
        e.tags.push("工作".into());
        e.set_unprotected(fields::URL, "https://mail.example.invalid");
        e.set_unprotected(fields::NOTES, "上一版合成备注。");
        e.add_attachment(
            "acceptance.txt",
            Value::unprotected(b"synthetic old attachment".to_vec()),
        );
        let mail = e.id();
        let previous = (*e).clone();
        e.history.get_or_insert_default().append_entry(previous);
        e.set_unprotected(fields::NOTES, "仅供工作区验收使用。");
        let mut g = root.add_group();
        g.name = "Work".into();
        let mut vpn = g.add_entry();
        vpn.set_unprotected(fields::TITLE, "Synthetic VPN");
        vpn.set_unprotected(fields::USERNAME, "network");
        vpn.tags.push("工作".into());
        let mut ops = g.add_group();
        ops.name = "运维".into();
        let mut production = ops.add_group();
        production.name = "生产".into();
        let mut east = production.add_group();
        east.name = "华东".into();
        let mut nested = east.add_entry();
        nested.set_unprotected(fields::TITLE, "同步服务");
        nested.set_unprotected(fields::USERNAME, "sync-east");
        nested.set_protected(fields::PASSWORD, "synthetic-nested-only");
        mail
    };
    assert!(db.edit_entry_attachments_without_history(
        mail,
        &["acceptance.txt"],
        &[("acceptance.txt", b"synthetic current attachment")],
    ));
    let credentials = DatabaseKey::new().with_password("synthetic-fixture-only");
    let mut bytes = Vec::new();
    db.save(&mut bytes, credentials.clone()).expect("save");
    std::fs::write(out, &bytes).expect("write");
    if let Some(compound_path) = paths.next() {
        db.config.version = DatabaseVersion::KDB4(0);
        // The first synthetic file also serves as an arbitrary-byte key file.
        let combined = credentials
            .with_keyfile(&mut bytes.as_slice())
            .expect("key file");
        let mut output = std::fs::File::create(compound_path).expect("compound fixture");
        db.save(&mut output, combined)
            .expect("save compound fixture");
    }
}
