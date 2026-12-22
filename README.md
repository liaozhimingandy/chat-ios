# AIM iOS（原生 SwiftUI 客户端）

AIM 即时通讯的 iOS 原生客户端。功能基准是 Android 客户端 `D:\temp\im\chat`，
IM/RTC 业务能力来自 AIM Go Core SDK（通过 `AIMSDK` 的 Swift 门面 + C ABI 统一协议），
iOS 侧只做 UI、平台能力适配和业务编排，**不在 Swift 里重写 IM 业务逻辑**。

- 部署目标：iOS 16.0
- 语言：Swift 5.9 / SwiftUI（少量 UIKit：相机、扫码、Safari、CallKit）
- 工程生成：XcodeGen（`project.yml`），仓库不提交 `.xcodeproj`
- 包名（Bundle ID）：`com.alsoapp.aim`；OIDC 回调 scheme：`com.alsoapp.aim.auth.logto`（由 bundle id 派生，见 `docs/bundle-id.md`）
- CI：GitHub Actions（macOS Runner）→ `.github/workflows/ios-build.yml`

## 目录结构

```
ChatIOS/
  App/          应用入口、组合根（AppEnvironment）、Tab 骨架、本地通知
  Core/         配置、错误、会话 ID 规则、JWT、消息与内容模型、格式化
  SDK/          AIMBackend 协议 + 真实实现（AIMSDK）+ 显式不可用实现
  Network/      HTTP 信封、账户中心/AIM 认证接口、Token Broker
  Auth/         Logto OIDC + PKCE、会话管理、设备身份
  Storage/      Keychain、多账号会话库、设置、通话记录
  Features/     Messages / Chat / Contacts / Discovery / Me / Calls / Browser / QR（邀请二维码）
  Components/   通用 UI 组件
  Resources/    Info.plist（Release 严格 ATS）、Info-Debug.plist（本地开发例外）
Tests/AimIOSTests/   纯逻辑单测（无网络、无 UI）
docs/          Android 审计、迁移对照表、SDK 能力缺口、二维码/邀请说明
.github/workflows/ios-build.yml
```

## 本地构建（需要 macOS + Xcode）

```bash
brew install xcodegen

# 1) 仅 UI/逻辑（不链接 IM SDK，App 会明确提示「IM 能力未就绪」）
./scripts/generate-project.sh
open ChatIOS.xcodeproj

# 2) 链接 AIM SDK（sdk/ 里已放好官方发布包）
python3 scripts/inspect-sdk.py sdk                                # 先看状态/版本，确认能链接
./scripts/generate-project.sh --with-sdk
```

> Windows 上无法编译本工程（无 Xcode）。工程以 GitHub Actions 的 macOS Runner 作为权威编译环境。

### AIM SDK 二进制

`sdk/` 是 **`aim-sdk-core` 的官方 iOS 发布包原样副本**（不手改）：SwiftPM `Package.swift` +
`Sources/CAIM`（C 头模块）+ `Sources/AIMSDK`（Swift 门面）+ `AIMCore.xcframework`（预编译静态库，
device arm64 + simulator arm64/x86_64）+ `build-info.json` / `SHA256SUMS`。

App 侧只链接预编译产物，**构建 App 不需要 Go / cgo，也不会重新编译 Go Core**。
当前版本与提交记录在 `sdk/build-info.json`；来源、校验方式与升级步骤见 `sdk/VENDORED.md`。

校验分两层，都随包提供：

```bash
python3 scripts/inspect-sdk.py sdk                              # 状态归类：full / device / none / invalid
python3 sdk/verify-artifact.py sdk/AIMCore.xcframework --min-ios 16.0   # 官方校验器（平台/架构/minos）
```

## CI（GitHub Actions）

`.github/workflows/ios-build.yml`：

| Job | 触发 | 内容 |
| --- | --- | --- |
| `verify-sdk` | push / PR / 手动 | 用 `scripts/inspect-sdk.py`（内部调用发布包自带 `sdk/verify-artifact.py`）校验 `sdk/AIMCore.xcframework` 的切片平台/架构/最低系统，输出 `none`/`device`/`full` 与 SDK 版本 |
| `build` | push / PR / 手动 | 选择 Xcode、XcodeGen 生成工程、解析 SwiftPM 依赖、Debug 编译、单元测试（`.xcresult`）、Release 编译、未签名 `.xcarchive`、产物上传 |
| `signed-ipa` | push / PR / 手动 | 仅当配置签名 Secrets 时导入证书、签名归档、导出 IPA（产出明确标为 IPA，不和无签名归档混谈） |

SDK 状态决定行为：`full`（含模拟器切片）→ 带 SDK 编译并跑测试；
`device`（仅真机切片）→ 带 SDK 编译/归档，单测退回不链接 SDK；
`none` → 全部走不链接 SDK，App 显式提示「IM 能力未就绪」。

签名相关 Secrets（全部可选，不配置则只做无签名构建）：

```
APPLE_CERTIFICATE_BASE64
APPLE_CERTIFICATE_PASSWORD
APPLE_PROVISIONING_PROFILE_BASE64
APPLE_TEAM_ID
APPLE_BUNDLE_ID
```

`ASC_KEY_ID` / `ASC_ISSUER_ID` / `ASC_PRIVATE_KEY` 仅在需要上传 App Store Connect 时使用，
默认**不**自动上传、**不**自动发布 TestFlight。

## 配置与环境

| 项 | Debug | Release |
| --- | --- | --- |
| API | `http://192.168.0.105:10002` | `https://api-im.alsoapp.com` |
| WebSocket | `ws://192.168.0.105:10001` | `wss://api-ws.alsoapp.com` |
| ATS | 仅对 `192.168.0.105` / `localhost` 开例外（`Info-Debug.plist`） | 完全严格，无例外 |
| 账户中心 | `https://account.alsoapp.com/`，clientId `tgepy9wjp0tufuwnkl4o7` | 同上 |
| 回调 | `com.alsoapp.aim.auth.logto://callback` | 同上 |

Debug 还支持在「我的 → 通用 → 服务器」里临时改地址（只写内存，不持久化到 Release 配置）。

## 安全与数据隔离

- Token/会话存 Keychain（`AimKeychain`），不写 UserDefaults。
- 每个 AIM 账号有稳定的 `localAccountID`（首次登录生成后固定），本地目录、通话记录、Outbox 都按它隔离。
- 设备 ID 首次安装生成后存 Keychain，重装/重连/刷新 Token 都不变。
- Release 不开 ATS 例外、不关闭 TLS 校验。

## 已知限制

1. **AIM Core 二进制不合法**：现有分发产物是 macOS 动态库，iOS 无法链接；需要 SDK 仓库按其 CI 重新产出
   iOS 静态库并打成 `AIMCore.xcframework`（`-target` 必须显式指定），详见 `sdk/VENDORED.md`。
   在此之前的构建不链接 SDK，App 走 `AIMUnavailableBackend`，显式报「SDK 未链接」，不会返回假数据。
2. `AIMMediaEngine` 缺少 `public init`：已在 vendored 副本里以 PATCH-01 修复；上游需合并同一补丁。
3. CallKit / PushKit / 后台来电 / 音频路由 / 摄像头必须在真实 iPhone + 有效 VoIP 证书下验证，
   CI 只能证明「编译通过」。
4. 账户中心（Logto）需要为 iOS 注册 Native App 并登记上面的回调 URI，否则真机登录会失败。

详见 `DELIVERY-REPORT.md` 与 `BUILD-REPORT-ROUND2.md`。
