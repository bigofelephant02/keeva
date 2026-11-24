# 普通安全保存的历史验证

现行正文见 [安全保存合同](../../.trellis/spec/vault_application/backend/safe-save.md) 和 [备份事务](../../.trellis/spec/vault_application/backend/backup-transaction.md)。以下原始验证记录对应当时的源码与构建。

## 当前源码验证

- Application107/Native42共149项通过，含备份后插入第二个durable candidate并拒绝旧保存、随后可单独保存的新回归；严格Clippy默认reader及all-features通过，fmt通过。初轮修复了sibling方法可见性与默认特性unused imports，失败日志保留。
- FRB2.13真实生成Rust/Dart绑定。Flutter471项及完整analyze通过，含26项新adapter、原mutation-once/save-only retry及过代撤销。严格Swift真实合成writer/harness通过，主ABI10/local ABI1保持，scope ABI明确升2。
- Release23真实隔离Sandbox：每日关闭时保存并独立重开，没有新增备份；开启后注入目录失败，原库密文不变，编辑器保留已接受修改。恢复目录后只重试save，恰1份自动快照等于此次保存前密文；历史4→5没有重复修改。KeePass完整Canonical字段/历史/二进制/元数据比较及独立重存再比较、KeePassXC两份文件的当前附件字节均通过；原input未变。正常退出后冷启动自动定位正确文件，解锁显示最终条目与5版历史，没有旧书签恢复错误。

证据：typed-safe-save-gui-evidence.json及evidence/typed-safe-save-*；Release23构建/签名见evidence/release23-build.log。独立比较首轮CLI传了不被命令入口接受的测试mode，改为既有password入口参数后运行，不放宽比较器或修改产品。

## 保持开放

仅证明AES-AES纯密码这一GUI切片及所列测试，不是完整F2/故障/凭据/算法/发布矩阵。高风险修改分类与mutation、另存为、整库恢复，以及字段值/历史/附件等其余typed业务接口仍有旧Swift/MethodChannel编排。A-05、A-04和G项不据此关闭；固定顶层26/37完成、11未完成。

## 复现入口

固定工具链下使用`RUST_TEST_THREADS=1 cargo test --locked -p vault_native -p vault_application --all-features --lib`、同包`cargo clippy --all-features --lib -- -D warnings`及默认特性Clippy；中国镜像/轻量debug配置可显式按AGENTS添加。Flutter在apps/desktop执行`fvm flutter test --no-pub`及`fvm flutter analyze --no-pub`。`python3 scripts/verify_local_product.py`验证当前源码实际Native archive与Swift harness，`python3 scripts/run_macos.py --build-only`构建唯一Release。

GUI用独立KeePass引擎create-fields的AES-AES合成输入，经上一个主密码实机切片后保留3版历史，复制为新路径。依次关闭自动备份编辑、开启自动备份注入自有目录失败并重试；不得指向真实库或用户备份目录。保存两阶段为off.kdbx/on.kdbx后，当前EngineProbe的compare-typed-save/resave-typed-save以phase1/2完整比较。GUI目录、文件hash及此次截图在receipt中；fixture只保留于内部target验证范围，不打包或交付为应用。
