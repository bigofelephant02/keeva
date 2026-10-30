# 当前库凭据修改：Native 四模式定向互操作

这是现有凭据状态机和实际 Native / Swift 保存链路的定向证据，用于补充 Flutter 一次保存表单的测试。它不是 GUI 输入新凭据的验收，也不是完整 V1 / F2 放行。

## 本轮实际通过

- AES KDF + AES cipher，旧模式与新模式各为密码、密码加密钥文件、仅密钥文件、空密码加密钥文件，**16 种转换 / 48 份保存快照**全部通过。
- 每个场景先拒绝空的完整凭据，再接受新凭据；旧 revision 拒绝。接受新候选时原文件尚未修改。
- 锁定后旧凭据不能恢复新密钥加密的私有候选，新凭据能恢复并安全保存。随后新凭据继续编辑、保存，再恢复原凭据并经加密恢复链路保存。
- 每份快照由独立 KeePass 引擎比较完整元数据、当前及历史字段、二进制附件，再独立重存并重复比较；KeePassXC 逐项核对当前附件实际字节。
- 全部输入原库保持字节不变。仅合成凭据和临时目录，没有读取真实用户库，也未在 GUI 输入或提交任何新凭据。
- 四项 Python 规划/参数测试通过：默认仍 96 个唯一场景；选单个算法仍覆盖 16 种完整转换；重复筛选不重复创建工作区；非法模式或未验证的 archive 复用被拒绝。

完整结果、每份加密快照 hash 和 Native 来源见 [credentials-aes-transition-evidence.json](credentials-aes-transition-evidence.json)。日志保存在 `docs/specification/evidence/`。

## 复现与范围选择

```sh
python3 -m unittest discover -s scripts -p test_verify_credentials.py
python3 scripts/verify_credentials.py --profile aes-aes --reuse-native-build \
  --native-archive-sha256 "$KEEPLUNE_VERIFIED_NATIVE_SHA256"
```

`--credentials-old` 和 `--credentials-new` 可显式缩小模式范围，均支持重复指定多个值；不指定时各包含四种模式。不指定任何筛选仍为原来的六算法组合 × 16 种转换 = 96 个场景。

复用必须提供当前源码 Native 构建记录中的 SHA256，使用 `verify_recycle.native_build_record` 校验实际静态库身份、输入新鲜度及记录源码观察指纹。固定复用 `target/local-product/release/libvault_native.a`，仍严格编译当前 Swift harness。此次没有运行 Cargo；C# 源码和比较器未改，沿用原工具的缓存增量构建和源码完整性检查。

## 仍未证明

- 本轮只执行 AES-AES 的 16 例，不是把旧 96 例矩阵标为重新通过。
- 真实 GUI 凭据输入与确认、真实 Sandbox 授权、高风险备份的实际创建/失败阻断、完整取消/故障验收需单独记录。
- 不能据此勾选完整 F-03、A-04、G 阶段或 V1 发布关卡。
