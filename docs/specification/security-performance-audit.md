# 安全与性能审计切片（G-02b）

日期：2026-10-27。审计对象为本地 Release 构建、ad-hoc 签名、合成数据环境。

2026-11-02 依赖扫描已补做并发现、修复已知依赖漏洞，详见 [dependency-audit.md](dependency-audit.md)。以下权限、体积与性能数字仍是 10 月 27 日的历史样本，不能当作当前版本的验收证据。

## Release 权限

`codesign -d --entitlements :-` 显示：

| entitlement | 值 |
| --- | --- |
| `com.apple.security.app-sandbox` | true |
| `com.apple.security.files.user-selected.read-write` | true |
| `com.apple.security.files.bookmarks.app-scope` | true |

- 没有 `network.client` / `network.server`；
- 没有临时异常、JIT 或调试 entitlement；
- Release 仅使用用户选择文件与 app-scope bookmark。

## Bundle 扫描

- 产品源码中无 `fixture-only` / `synthetic-*` / `KEEPLUNE_TEST_*`；
- 整个 `.app` 未发现这些测试字符串；
- 产品 Swift/Dart 源码未发现 `NSLog` / `os_log` / `debugPrint` / `print(` 记录秘密；
- 主可执行文件仅链接系统框架（Foundation/AppKit/SwiftUI/Security/CryptoKit/LocalAuthentication 等），未链接网络框架或第三方 dylib。

## 依赖

- 10 月 27 日未安装 `cargo audit`，当时未做在线扫描；11 月 2 日三个 Rust 锁文件的修复及在线复扫结果见上方增量记录；
- `cargo tree -d` 发现：
  - `base64` 0.22（vendored keepass）与 0.23 并存；
  - 该重复来自 vendor 依赖，不直接引入网络/序列化面；记录为后续依赖收敛项。

## 性能基线（欢迎页空载）

| 指标 | 值 |
| --- | --- |
| 启动后 6 s RSS | 131,840 KiB（约 128.8 MiB） |
| CPU | 0.0% |
| 可执行文件 | 4.46 MiB |
| `.app` 体积 | 29.7 MiB |

测量为单次本地采样，未使用 Instruments/leaks；不能替代正式性能验收。

## 未覆盖

- App Sandbox 实际拒绝/重试路径；
- 真实 ENOSPC、外部写入时序；
- 内存泄漏、长时间运行、超大库性能；
- Developer ID 签名、公证、Gatekeeper 首次启动；
- Dart/系统依赖扫描与第三方安全审计；Rust 在线扫描已补充，但不替代完整安全验收。

## 2026-11-02：FRB panic脱敏实现（待用户运行验收）

新增专用FRB Handler，通过生成器自然引用api静态注册，不修改vendor或第三方依赖。prepare解码、worker、sync及async每次poll都进入受保护边界，panic编码固定文案且不传回溯，原payload不交给默认Dart错误编码；与C边界共用host失效规则。私有marker区分已处理panic，避免同一错误再次清理之后创建的host；不靠字符串判断。线程局部guard不可Send，不跨await。

主ABI27、FRB2及DTO不变；新增子进程合成sentinel、SSE编码和poll生命周期测试代码仅cfg(test)，不进入产品入口。此前的自动化输出保留在target；用户要求后未再追加验证，未构建Release94或更新正式应用。这里记录实现，不宣称整个安全审计、真实Dart端/系统崩溃报告或内存保密性已放行。
