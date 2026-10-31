# 类型化密码生成合同

对应A-05af和PRD§8。generate_password接明确BridgePasswordOptions，generate_passphrase接words；返回epoch/revision、单个候选与entropy_bits。所有生成、CSPRNG和固定词表来自原Core，不另写采样或强度算法，不依赖写授权。Native读取同HostRegistry，前后检查相同host/session/epoch/revision，迟到结果失败清理后不可发布。

Flutter只接预览并核当前workspaceBaseRevision、instance及不可变phase对象。旧实例/锁定/保存阶段切换（包括同帧回跳）的候选不得显示。原生成器选项变化清预览、显式使用才改草稿、取消不保存和随机性下界说明保持。Native的generatePassword业务case及5个死分页查询case已删除；C ABI仍为内部兼容验证保留。

Native87、默认/all-features all-targets严格Clippy、真实FRB、Flutter721/analyze、Swift解析和四凭据归档harness通过。Release36随机/重新生成/六词短语的预览、提示、取消、锁定实际通过，cipher完全未改。GUI未点击使用或复制候选，未输入或提交新凭据，未拍候选截图，未打印值。Widget覆盖使用仅草稿/复制/撤销不能冒充这些实机提交。

macOS AX把生成入口与密码行合并的观察仍需独立动作/键盘/VoiceOver复核，归B-06。托管String物理擦除、全P0/F2/安全审计和完整发布门槛仍未通过。详见evidence/typed-generator-2026-10-31/。
