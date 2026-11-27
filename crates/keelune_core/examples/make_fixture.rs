//! 生成本地走查用测试库：`cargo run -p keelune_core --example make_fixture -- <路径>`。
//! KDBX 4.1、不设库名（复现“打开真实文件无库名”路径），主密码统一 123456。
//! 数据均为虚构，仅用于手工验收。

use keepass::{
    Database, DatabaseKey,
    config::{DatabaseVersion, KdfConfig},
};

const PASSWORD: &str = "123456";

/// 条目：标题、用户名、密码、网址。
type Entry<'a> = (&'a str, &'a str, &'a str, &'a str);
/// 分组：组名与其条目。
type Group<'a> = (&'a str, &'a [Entry<'a>]);

fn main() {
    let path = std::env::args()
        .nth(1)
        .unwrap_or_else(|| "target/fixtures/keepass.kdbx".into());
    let mut db = Database::new();
    db.config.version = DatabaseVersion::KDB4(1);
    // 与 kdbx::default_kdf 相同（该模块为 crate 私有）。
    db.config.kdf_config = KdfConfig::Argon2id {
        iterations: 3,
        memory: 64 * 1024 * 1024,
        parallelism: 2,
        version: argon2::Version::Version13,
    };
    db.meta.database_name = None;

    let groups: [Group; 3] = [
        (
            "工作",
            &[
                (
                    "公司邮箱",
                    "zhang.wei@example.com",
                    "Mail#2026",
                    "https://mail.example.com",
                ),
                (
                    "代码仓库",
                    "zhangwei",
                    "Git!repo42",
                    "https://git.example.com",
                ),
            ],
        ),
        (
            "个人",
            &[
                (
                    "网上银行",
                    "6222000011112222",
                    "Bank$9876",
                    "https://bank.example.com",
                ),
                (
                    "视频会员",
                    "zw@example.net",
                    "Video%55",
                    "https://video.example.net",
                ),
            ],
        ),
        (
            "社交",
            &[("论坛", "weiwei", "Forum^321", "https://bbs.example.org")],
        ),
    ];
    {
        let mut root = db.root_mut();
        for (group, entries) in groups {
            let mut g = root.add_group();
            g.name = group.into();
            for (title, user, pass, url) in entries {
                let mut e = g.add_entry();
                e.set_unprotected("Title", *title);
                e.set_unprotected("UserName", *user);
                e.set_protected("Password", *pass);
                e.set_unprotected("URL", *url);
            }
        }
    }

    let mut out = vec![];
    db.save(&mut out, DatabaseKey::new().with_password(PASSWORD))
        .expect("保存失败");
    let back = Database::open(
        &mut out.as_slice(),
        DatabaseKey::new().with_password(PASSWORD),
    )
    .expect("读回校验失败");
    assert!(back.meta.database_name.is_none());
    if let Some(dir) = std::path::Path::new(&path).parent() {
        std::fs::create_dir_all(dir).expect("建目录失败");
    }
    std::fs::write(&path, &out).expect("写盘失败");
    println!("已生成 {path}（{} 字节，密码 {PASSWORD}）", out.len());
}
