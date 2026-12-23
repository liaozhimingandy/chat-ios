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
  Features/     Messages / Chat / Contacts / Discovery / Me / Calls / Browser / QR（邀请二维码）/ Search（全局与聊天记录检索）
  Components/   通用 UI 组件
  Resources/    Assets.xcassets（App 图标）、Info.plist（Release 严格 ATS）、Info-Debug.plist（本地开发例外）
Tests/AimIOSTests/   纯逻辑单测（无网络、无 UI）
docs/          Android 审计、迁移对照表、功能核对、SDK 能力缺口、二维码/邀请说明、图标说明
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

## 图标

App 图标走 Asset Catalog：`ChatIOS/Resources/Assets.xcassets/AppIcon.appiconset/`，
设计侧的资源在 `app/icons/ios/AppIcon.appiconset`，整份进来后由
`ASSETCATALOG_COMPILER_APPICON_NAME: AppIcon` 指定。

改完图标先跑校验（无需 Xcode）：

```bash
python3 scripts/check-icons.py
```

细节（尺寸表、alpha 要求、页面图标怎么加、和 Android 资源的对应关系）见
[`docs/icons.md`](docs/icons.md)。

## CI（GitHub Actions）

`.github/workflows/ios-build.yml`：

| Job | 触发 | 内容 |
| --- | --- | --- |
| `gate` | push / PR / 手动 | 多 ref 去重（tag > main > master > develop）+ 用 `scripts/inspect-sdk.py`（内部调用发布包自带 `sdk/verify-artifact.py`）校验 `sdk/AIMCore.xcframework` 的切片平台/架构/最低系统，输出 `none`/`device`/`full` 与 SDK 版本 |
| `build`（Build & Test） | push / PR / 手动 | 选择 Xcode、XcodeGen 生成工程、解析 SwiftPM 依赖、Debug 编译、单元测试（`.xcresult`）与日志上传 |
| `archive` | push / PR / 手动 | 与 `build` **并行**：XcodeGen 生成工程、`xcodebuild archive` 直接产出 Release 未签名 `.xcarchive`（不再单独跑一遍 Release 编译），校验完整性并上传 |
| `signed-ipa` | push / PR / 手动 | 仅当配置签名 Secrets 时导入证书、签名归档、导出 IPA（产出明确标为 IPA，不和无签名归档混谈） |

构建耗时要点（同一台 `macos-15-intel`，从约 31 分钟降到 12 分钟量级）：

- XcodeGen 用官方 release zip 直下（2MB 级）并缓存到 `~/.xcodegen/<version>`，不再 `brew install`（那一步实测 6~9 分钟）；brew 仅在下载失败时兜底且关闭 auto-update。
- Debug 编译/单测与 Release 归档拆成两个并行 job，不再串行等最慢的一步。
- 去掉重复的 `Build Release`：`xcodebuild archive` 本身就会编 Release。
- 模拟器 destination 优先从 `xcrun simctl` 取（毫秒级），只有取不到才退回 `-showdestinations`（要加载工程并解析 SwiftPM，约 80 秒）。
- `COMPILER_INDEX_STORE_ENABLE=NO`（CI 不需要索引库），归档步骤加 `-quiet` 压缩日志体积。
- LiveKit 等 SwiftPM 依赖用 `actions/cache` 缓存 `~/Library/Caches/org.swift.swiftpm`，省掉每次重新 clone/fetch。
- 删掉纯留痕的 `-showBuildSettings` 步骤（约 30 秒）与独立的 `verify-sdk` job（并入 `gate`）。
- 想再快一倍可把仓库变量 `IOS_RUNNER` 设为 `macos-15`（arm64），代价是排队更久、可能被取消。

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
| API | `https://api.aim.alsoapp.com` | `https://api.aim.alsoapp.com` |
| WebSocket | `wss://ws.aim.alsoapp.com` | `wss://ws.aim.alsoapp.com` |
| 文件 | `https://file.aim.alsoapp.com`（仅标识） | `https://file.aim.alsoapp.com`（仅标识） |
| RTC | `https://rtc.aim.alsoapp.com`（仅标识） | `https://rtc.aim.alsoapp.com`（仅标识） |
| ATS | 严格 ATS，仅保留 `localhost` / 本地网络调试例外（`Info-Debug.plist`） | 严格 ATS，无任何明文例外 |
| 根证书 | 内置 `ChatIOS/Resources/root.crt`（来源 `chat/ca/root.crt`），用于 HTTPS 校验与 Go Core `tlsCaPem` | 同左 |
| 账户中心 | `https://account.alsoapp.com/`，clientId `tgepy9wjp0tufuwnkl4o7` | 同上 |
| 回调 | `com.alsoapp.aim.auth.logto://callback` | 同上 |

“仅标识”的含义：客户端不拼接文件与 RTC 域名。上传地址由上传接口返回，RTC 房间名与 Token 由信令下发，
`AimFileBaseURL` / `AimRTCBaseURL` 只用于「关于」「服务器」页展示当前环境，便于排障对照。

Debug 还支持在「我的 → 通用 → 服务器」里临时改地址（只写内存，不持久化到 Release 配置）。

## 安全与数据隔离

- Token/会话存 Keychain（`AimKeychain`），不写 UserDefaults。
- 每个 AIM 账号有稳定的 `localAccountID`（首次登录生成后固定），本地目录、通话记录、Outbox 都按它隔离。
- 设备 ID 首次安装生成后存 Keychain，重装/重连/刷新 Token 都不变。
- 生产服务统一使用 HTTPS/WSS，Release 采用严格 ATS，不放开任何明文例外；HTTPS 校验信任系统 CA 与 App 内置根证书，不关闭 TLS 校验。

## 已知限制

1. **AIM Core 二进制不合法**：现有分发产物是 macOS 动态库，iOS 无法链接；需要 SDK 仓库按其 CI 重新产出
   iOS 静态库并打成 `AIMCore.xcframework`（`-target` 必须显式指定），详见 `sdk/VENDORED.md`。
   在此之前的构建不链接 SDK，App 走 `AIMUnavailableBackend`，显式报「SDK 未链接」，不会返回假数据。
2. `AIMMediaEngine` 缺少 `public init`：已在 vendored 副本里以 PATCH-01 修复；上游需合并同一补丁。
3. CallKit / PushKit / 后台来电 / 音频路由 / 摄像头必须在真实 iPhone + 有效 VoIP 证书下验证，
   CI 只能证明「编译通过」。
4. 账户中心（Logto）需要为 iOS 注册 Native App 并登记上面的回调 URI，否则真机登录会失败。

详见 `DELIVERY-REPORT.md` 与 `BUILD-REPORT-ROUND2.md`。
