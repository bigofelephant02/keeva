# 依赖安全审计与更新（2026-11-02）

本切片覆盖主工作区、vendored keepass 独立测试和 fixture bridge 三个已跟踪的 Cargo.lock。只更新 ctutils 0.4.3 → 0.4.7，以及 vendor 独立测试锁中的 Tokio 1.54.0 → 1.54.1；不改变业务接口、KDF 参数或 KDBX 格式。

## 发现与修复

- [RUSTSEC-2026-0385](https://rustsec.org/advisories/RUSTSEC-2026-0385.html)：ctutils 的掩码生成及部分比较可能产生依赖秘密的分支。三个旧锁均命中。实际 local-product 依赖链经 digest/HMAC/SHA/keepass 使用该包，不能当成纯测试依赖。公告修复下限为 0.4.4，本次选择带后续平台加固的 0.4.7，见 [上游变更记录](https://github.com/RustCrypto/utils/blob/master/ctutils/CHANGELOG.md)。这是已知依赖漏洞修复，不是应用受攻击的证据，也不等于自行完成恒定时间审计。
- [RUSTSEC-2026-0384](https://rustsec.org/advisories/RUSTSEC-2026-0384.html)：Tokio 1.54.0 的多线程 Interval 竞争问题，且该版本已撤回。只在 vendor 独立测试锁命中；主工作区/fixture bridge 未命中。升级至公告修复版本 1.54.1，不把锁文件扫描等同实际调用了受影响 API。

## 可重复审计

使用官方 cargo-audit 0.22.2 的 macOS arm64 预编译工具；下载资产 SHA-256 为 `ec7ca4263769593df4d909be85b94a6b79efa2897be5d2bb8ebd516e823175af`，与 GitHub release API 对应资产匹配。此检查不是独立构建证明。工具、下载包、公告数据库均只在 target，不进入产品或仓库。

```sh
python3 scripts/verify_dependency_audit.py \
  --cargo-audit target/security-tools/cargo-audit/0.22.2/bin/cargo-audit \
  --database target/security-tools/rustsec-advisory-db \
  --output target/security-audit/patched
```

入口首轮在线更新数据库，其余两个范围使用同一数据库；显式核验本地 Git commit 和干净状态，因为 cargo-audit 的 no-fetch JSON 不含 commit。三个锁摘要前后不变，未忽略公告，未按平台或严重程度过滤，保留撤回版本检查并拒绝警告。缺失/无效 JSON、扫描失败或不完整数据库不能通过。此在线检查独立于离线 Foundation，避免每次开发构建下载/编译审计工具。

本轮数据库 commit `2295466c4e9df26647fd67d8fa1c705ac2fc7f81`、1395 条公告、最后更新 2026-10-30。三个范围升级后均无已知漏洞、无警告；这只表示该数据库时点的扫描结果，不覆盖 Dart/原生系统依赖或未知漏洞。

原始前后报告与 lock SHA-256 见 [evidence/dependency-audit-2026-11-02](evidence/dependency-audit-2026-11-02/)。审计入口的七个回归包括已知漏洞但进程 exit 0、撤回版本、忽略公告、缺少数据库来源、进程失败但报告正常、空输出，以及正常报告。每次执行先删除旧 summary，失败不能留下上轮绿色结果。

## 验收边界

Foundation 67 阶段全通过，392.787 秒。KeePassLib 2.61.1 与 KeePassXC 2.7.12 的 24 组合成矩阵通过：AES/Argon2d/Argon2id KDF、AES/ChaCha 加密、四种凭据模式，逐项验证语义、当前/历史附件字节、独立重存重开、正确/错误凭据和锁定。源码、独立引擎完整性与原密文未变均经既有 verifier 检查；原始输出、计时与运行时依赖图保留在证据目录。不是完整 F2/实机辅助功能或未知漏洞审计。

没有更新正式安装应用；已有安装包不能据源码锁文件修复声称已升级。G-02 仍开放，完整性能/安全审计、发布签名公证及其他 V1 验收不由本扫描替代。顶层仍为 30/37 完成、7 项未完成。

## Flutter/Dart公共托管依赖在线扫描

2026-11-02T02:16:34Z，以当前`apps/desktop/pubspec.lock`枚举全部46个依赖，其中39个公共hosted包（包括开发/传递依赖）按锁定名称与版本查询OSV Pub生态，完整一页响应39项，无已知漏洞命中。7个Flutter SDK包显式列为未覆盖，不把SDK的0.0.0版本当作可审计的Pub发布版本；固定Flutter3.47.7不等于SDK/engine已安全放行。没有更新任何依赖、锁文件或应用。

复现命令（开发环境需要PyYAML，本机已有；不自动安装审计依赖）：

```sh
python3 -m unittest discover -s scripts -p test_verify_dart_dependency_audit.py -v
python3 scripts/verify_dart_dependency_audit.py --output target/security-audit/dart
```

入口严格检查公共registry/镜像与包名、锁定archive SHA格式；遇到git/path/私有源即拒绝将扫描称为完整。禁止ignored_advisories，重复YAML键拒绝。API分页逐包继续读取，缺项/异常结构/循环分页/网络或HTTP失败不通过；输出前复核lock、pubspec、FVM pin的原始bytes未变，每次先移除旧summary，不能保留旧绿结果。所有命中均算失败，不按severity或平台过滤，不判断实际利用性。6项回归包括跨页发现漏洞、部分响应、坏结构/重复页、来源/抑制/重复键、锁变化及网络失败清除旧结果，全部通过。

原始请求/响应、UTC、输入hash、逐包结果及SDK未覆盖名单见[evidence/dart-dependency-audit-2026-11-02](evidence/dart-dependency-audit-2026-11-02/)。这只是在线响应时点的公开已知漏洞扫描，不是OSV数据库完整性快照或对上游供应链/未知漏洞的保证，不替代SDK/引擎、原生框架、二进制和应用自身的安全审计。未重复无变化的Rust/Flutter构建及Foundation，无正式应用更新；G-02仍开，固定30/37、7未完成。

依据：[Dart官方安全公告说明](https://dart.dev/tools/pub/security-advisories)、[OSV官方querybatch与分页合同](https://google.github.io/osv.dev/post-v1-querybatch/)、[OSV Pub生态](https://osv.dev/list?ecosystem=Pub)。不把无命中解释为发布审核已完成。

## Flutter/Dart SDK固定版本安全维护（实现完成，运行版本待用户验证）

已将.fvmrc从Flutter3.47.7调整为3.47.8，实际工具链为Dart3.13.7，对应公开Git tag 737ba8f885dc774b53b442759999a312c9461e4e。现有pubspec.lock未升级。上游GHSA-frr6-h895-5pxp的修复下限为该版本；公告明确macOS不受该TLS问题影响，Android/Windows及部分Linux受影响，不能称本次修复了已发生的macOS泄漏。其余7条Dart公开公告的修复版本均低于当前SDK；Flutter仓库当前无单独公开公告，不等于引擎第三方依赖无漏洞。

依据：[上游TLS公告](https://github.com/dart-lang/sdk/security/advisories/GHSA-frr6-h895-5pxp)、[Dart SDK公告列表](https://github.com/dart-lang/sdk/security/advisories)、[Flutter公告列表](https://github.com/flutter/flutter/security/advisories)。记录evidence/flutter-sdk-patch-2026-11-02/。SDK与资源由FVM安装，使用现有中国镜像配置，未新增本机代理或修改全局默认SDK。用户随后要求停止验证，Release94不再构建，整体运行验收交用户；旧归档93不包含该SDK调整。完整G-02仍未通过。
