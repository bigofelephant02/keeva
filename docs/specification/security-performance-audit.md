# 安全与性能审计切片（G-02b）

日期：2026-10-27。审计对象为本地 Release 构建、ad-hoc 签名、合成数据环境。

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

- 未安装 `cargo audit`，本轮无法做 RustSec 在线扫描；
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
- 在线依赖漏洞扫描与第三方安全审计。
