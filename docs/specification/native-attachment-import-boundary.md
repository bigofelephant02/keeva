# 附件导入的原生能力边界

A-05az核对结论：stageAttachment是允许保留的窄平台适配，不能仅因使用C传输就算作另一组Swift密码库业务。其他调用链应按 [第一原则](architecture-boundaries.md) 独立核对。

- Swift CoreBridge只负责NSOpenPanel、文件bookmark/借权读取、generation/session撤销、临时Data清理；名称来自用户所选文件的lastPathComponent。
- NativeLocalWriteBinding只将字节交给Rust暂存能力，返回随机opaque token及所选文件元数据；Rust attachment_staging负责名称/容量/host-writer-session-epoch-registration精确准入、预算与zeroizing暂存。
- Flutter只保存token/name/bytes及草稿意图，实际创建/替换/历史与expected revision仍由typed工作区执行。单token释放用于丢弃迟到文件选择结果；只被内部harness调用的全量释放包装已移出产品源码，C生命周期覆盖仍保留。

## 同次文件读取修复

readBounded在所有返回/异常路径以SDK支持的memset_s清理64KiB scratch；读取或稳定性检查失败时也清理当前累计Data，成功返回的Data仍由现有调用方负责。此前使用的explicit_bzero未被Swift Darwin模块导入，真实类型检查发现后已修复；严格Swift6 typecheck及完整Foundation66（179.546s）通过。证据见evidence/native-attachment-io-2026-11-01/及其引用的共享Foundation日志。

此结论不等于G-02内存审计通过：不保证Foundation增长时已释放的历史分配、所有CoW副本或readAuthorized更外层协调/授权尾检拒绝的成功结果已被擦除。后续安全审计须核对这些生命周期，不能靠本次源码defer证明全部物理内存清零。

已有Rust暂存测试涵盖锁定/撤权/关闭/销毁、revision、重复消费、取消及在途预算；Flutter涵盖旧文件选择不能进入新工作区。没有据此声称实际NSOpenPanel期间锁定已新验，也不把共享精确身份实现说成每种五元错配都有附件专项实测。
