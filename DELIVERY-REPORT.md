# AIM iOS 迁移交付报告

- 交付日期：2026-12-22
- Android 基准：`D:\temp\im\chat`（Kotlin / Compose，约 200 个 `.kt`）
- iOS 目标：`D:\temp\im\chat-ios`（Swift / SwiftUI，43 个源文件 + 4 个测试文件，约 9,100 行）
- 最终状态：**`AIM_IOS_BUILD_BLOCKED`**（见 G，理由不可回避）

---

## A. Android 功能审计

完整清单见 `docs/android-audit.md`。要点：

| 领域 | Android 实现位置 | 结论 |
| --- | --- | --- |
| SDK 桥接 | `core/aim-sdk/.../AimSdkManager.kt` | 直接使用 AIM SDK 的 Java 绑定产物，未在 Kotlin 重写 IM 逻辑 |
| 认证 | `core/aim-sdk/.../{AuthRepository,LogtoAuthManager,AimAuthApi,AimTokenBrokerApi}.kt` | Logto（OIDC+PKCE）→ `/auth/logto/exchange` 换 AIM Token；支持刷新、设备管理、二维码登录 |
| 会话/消息 | `ConversationRepository.kt`、`MessageRepository.kt`、`MediaRepository.kt`、`core/model/MessageContent.kt`、`Outbox.kt` | 文本/图片/语音/视频/文件/位置/引用/合并/名片/表情；发送态、撤回、删除、已读、草稿、置顶、免打扰 |
| 联系人/群组 | `ContactRepository.kt`、`GroupRepository.kt`、`GroupAvatarRepository.kt`、`GroupDissolvedRegistry.kt` | 好友申请、备注、黑名单；群创建/邀请/踢人/角色/转让/解散、群公告 |
| 通话 | `core/rtc/{CallRepository,CallStateRules,CallForegroundService}.kt` | 单聊与多人通话信令、状态机、前台服务、通知栏接听/挂断、通话记录 |
| 通知 | `core/notification/NotificationCoordinator.kt`、`CallActionReceiver.kt` | 消息通知、来电通知、跳转与会话解析 |
| 浏览器/链接 | `feature/browser/*`、`core/navigation/*` | WebView + 下载 + scheme 守卫 + 链接识别 |
| 存储 | `core/storage/{SettingsStore,SessionVault,DeviceIdentity,StorageConfig}.kt` | 账号隔离目录、加密会话、设备 ID |
| 设置 | `feature/profile/*`（15 个页面） | 资料、账号安全、设备、隐私、通知、聊天、字体、存储、权限、通用、黑名单、帮助、法务、关于、更新 |
| 搜索 | `feature/search/*` | 只有会话内/列表过滤，无全量检索 UI |

已实现但未完全暴露或存在缺陷：合并转发（服务端受限，有 `CapabilityNotes` 提示）、全局搜索、App 更新（仅提示）、部分 ROM 上通话前台服务被杀。

## B. iOS 迁移结果

逐项状态见 `docs/migration-matrix.md`。汇总：

- **已完成**：应用骨架与四 Tab、账户中心登录/Token/Keychain/多账号与设备管理、会话列表（置顶/免打扰/删除/标已读/搜索/草稿）、单聊与群聊、文本/图片/语音/视频/文件消息、发送态与失败重试、撤回、本地删除、引用回复、历史分页、已读、未读计数、好友与申请/备注/黑名单、群组全套管理、通话信令与状态同步、通话记录、扫一扫与我的二维码、应用内浏览器、设置页族、按账号隔离的本地存储。
- **部分完成**：表情（解析+渲染已做，选择面板未做）、转发（仅文本）、离线/多设备消息同步（逻辑就绪，未连真机验证）、多人通话（信令+UI 就绪，媒体受 SDK-GAP-01 阻塞）、CallKit/PushKit（代码就绪，需真机与 VoIP 证书）、文件下载缓存、内置浏览器（SFSafariViewController，无下载管理/多窗口）、扫码登录确认（接口已实现、无独立页面）。
- **受外部依赖阻塞**：LiveKit 媒体平面（SDK-GAP-01）、账号中心真机登录（Logto 需登记 iOS 回调）、VoIP 推送与后台来电（Apple 账号 + 证书）、CI 实跑（仓库未推送）。
- **未完成**：全局消息搜索、聊天设置（字体/背景）、存储设置、帮助/法务、权限说明页、App 更新、通话最小化小窗、声音提示。

未使用任何 Mock Repository / Fake API / 假消息：SDK 未链接时 `AIMUnavailableBackend` 让所有调用抛 `AimError`，UI 以「IM 能力未就绪」显式提示。

## C. iOS 技术架构

```
ChatIOS/
  App/       ChatIOSApp（入口/生命周期）· AppEnvironment（组合根 + 事件泵 + 角标 + Toast）· RootView（booting/signedOut/connecting/signedIn + 四 Tab）· NotificationService
  Core/      AppConfig（环境与 Logto 参数）· AimError（错误分类/鉴权判定）· ConversationIDs（si_/sg_ 规则 + peer 解析）
             JWT（payload 解析）· MessageModel · MessageContent（全部消息类型编解码）· Formatters
  SDK/       AIMBackend（协议，63 个能力）· AIMSDKBackend（真实实现，#if canImport(AIMSDK)）· AIMUnavailableBackend（显式不可用）· SDKModels（宽松 DTO）
  Network/   HTTPClient（errCode/errMsg 信封、operationID、双 Token 头）· AuthAPI（exchange/refresh/devices/revoke/logout-all/qr + Broker）
  Auth/      PKCE · LogtoAuthClient（OIDC discovery + ASWebAuthenticationSession）· AuthRepository · DeviceIdentity
  Storage/   Keychain · SessionStore · AppSettings · CallHistoryStore
  Features/  Messages · Chat · Contacts · Discovery · Me · Calls · Browser
  Components/ UIComponents（头像、角标、空态、错误条、设置行、加载）
```

- **SDK 接入**：Swift 走 `AIMSDK` 门面的 `AIMClient.core.callRaw`，即 Go Core 的统一协议（`aim.v1`），
  与 Android 使用同一套业务能力；Swift 只做「协议 JSON ↔ App 模型」翻译。事件经 `AsyncStream` 桥接为 `AimEvent`，
  在 `AppEnvironment` 统一分发到会话/联系人/群组/通话/通知。
- **UI**：SwiftUI 为主；原生 `TabView`、`NavigationStack`（保留系统返回手势）、`sheet/fullScreenCover`、`.searchable`、
  `confirmationDialog`/`alert`、安全区域与键盘避让、深浅色用系统语义色。UIKit 仅用于相机（`UIImagePickerController`）、
  扫码（`AVCaptureSession`）、Safari（`SFSafariViewController`）、CallKit。
- **数据**：消息/会话数据库由 AIM Core 管理（dataDir 按 `localAccountID` 隔离），Swift 侧不碰消息表结构。
- **安全**：Token/会话/deviceID 全部 Keychain；Release 严格 ATS（无明文例外），Debug 仅对 `192.168.0.105`/`localhost` 开例外。
- **通话**：`CallManager` 状态机（idle/outgoing/incoming/connecting/connected/reconnecting/ended）+ CallKit + PushKit + 轮询与事件纠偏；
  计时以 `rtc.call.connected` 为起点；LiveKit 渲染在 `LiveKitSurface`（`#if canImport(LiveKit)`）。

## D. SDK 能力缺口

完整清单见 `docs/sdk-gaps.md`。按严重度：

| 编号 | 缺口 | 影响 | 建议 |
| --- | --- | --- | --- |
| SDK-GAP-01 (P0) | `AIMMediaEngine` 无 `public init`，调用方无法 `setMediaEngine` | LiveKit 媒体平面无法挂载，音视频只能走信令 | 增加 `public override init()` 或 `AIMClient.useBuiltInMediaEngine()` |
| SDK-GAP-11 (P1) | `Package.swift` 用 `unsafeFlags` + 绝对路径链接 `libaim_sdk.a` | 作为远程 SwiftPM 依赖会被拒，路径不可移植 | 改为 `binaryTarget` + `AIMCore.xcframework` |
| SDK-GAP-12 (P1) | `libaim_sdk.a` 只能在 macOS 用 cgo 构建 | Windows 无法产出，CI 需私有仓库 token | 发布预构建 xcframework artifact |
| SDK-GAP-02 (P1) | 无 `im.forward` | 只能转发文本，媒体/合并转发缺能力 | 增加 `im.forwardMessage` |
| SDK-GAP-03/04/05 | 无消息搜索 / 服务端删除 / 单条已读回执 | 对应 UI 不做入口，不伪造 | 按需补协议 |
| SDK-GAP-06 | 无上传进度与下载接口 | 上传只有不确定态进度，下载走 URLSession 拉签名 URL | 增加进度事件/下载 API |
| SDK-GAP-07 | `im.sendText` 仅单聊 | 群聊改走 `im.sendMessage` 草稿（同一 Core 能力） | 保持 |
| SDK-GAP-08/09/10 | 无群昵称/群备注、无贴纸列表、无音频会话回调 | 对应入口不提供 | 按需补 |

外部依赖：Logto 需登记 iOS 回调（EXT-01）；`/auth/qr/*` 请求体字段需与服务端核对（EXT-02）；Apple 账号与 VoIP 证书（EXT-03）。

## E. 构建与测试结果

**本机无法编译，CI 未运行。这是本报告最重要的事实，不做任何美化。**

| 项目 | 结果 | 依据 |
| --- | --- | --- |
| 本机环境 | Windows 10/11 + PowerShell 7.6.4 | 当前执行环境 |
| `swift` / `swiftc` / `xcodebuild` / `xcodegen` / `go` | 均未安装 | 本机 `Get-Command` 结果 |
| Xcode 版本 | 未取得（需 macOS Runner） | 无 macOS |
| Swift 版本 | 未取得（目标 5.9） | 同上 |
| Debug 构建 | **未执行** | 无 Xcode |
| Release 构建 | **未执行** | 无 Xcode |
| 单元测试 | **未执行**（已编写 4 个测试文件、42 个用例） | 无 Swift 运行时 |
| GitHub Actions 运行 | **未运行** | 本地无 macOS；`chat-ios` 仓库有 remote 但零提交，推送需用户授权，本次未 push |
| 构建产物 | 无 `.xcarchive` / IPA | 同上 |
| IPA 签名 | 无 | 无证书、无 Apple 账号 |

已就绪的 CI：`.github/workflows/ios-build.yml`
（push / PR / workflow_dispatch；固定 `XCODE_VERSION=16.2` 并按需回退；XcodeGen 生成工程；SwiftPM 解析；
AIM SDK 静态库存在性检测；Debug 编译；单元测试 + `.xcresult`；Release 编译；未签名 `.xcarchive`；
上传日志/测试报告/归档/版本信息；可选 `sdk-framework` 与 `signed-ipa` job）。

未验证的正确性风险（诚实列出）：Swift 代码**一次都没被编译器检查过**，可能存在语法/类型错误，
必须等第一次 CI 运行后按日志修。已知高风险点：AVAudioSession 权限 API 的弃用告警、
`ASWebAuthenticationSession` 真机行为、`LiveKit` 公共 API 形态（`SwiftUIVideoView`/`firstCameraVideoTrack`）、
`UIRequiredDeviceCapabilities`、Info.plist 与 XcodeGen 的字段配合。

### E.1 本地能做的静态校验（已做）

| 校验 | 方法 | 结果 |
| --- | --- | --- |
| 工作流 YAML 合法性 | PyYAML 解析 `.github/workflows/ios-build.yml` | 通过，3 个 job（build / sdk-framework / signed-ipa），build 15 步 |
| 工程描述合法性 | PyYAML 解析 `project.yml`、`project-sdk.yml` | 通过，target 均为 ChatIOS + ChatIOSTests |
| Info.plist 合法性 | `plistlib` 解析 | 通过；Release 无 ATS 例外，Debug 仅 2 个域例外；后台模式 audio/voip/remote-notification |
| 括号配平 | 去除字符串与行注释后统计 `{}` | 47 个 Swift 文件（含测试）全部配平 |
| 类型重复声明 | 汇总 struct/class/enum 声明 | 无重复 |
| 协议实现完整性 | `AIMBackend` 63 个要求 vs 两个实现 | `AIMSDKBackend` / `AIMUnavailableBackend` 均无缺失 |
| SDK API 核对 | 逐条比对 `platforms/ios/Sources/AIMSDK/*.swift` | `callRaw`/`call`/`login`/`setToken`/`events`/`installLifecycle`/`AIMConfig` 参数均与调用侧一致 |
| SDK 缺口核实 | 读 `AIMMediaEngine.swift`、`core.go` 方法表 | 确认 `AIMMediaEngine` 无 public init；确认无 forward/search/delete 方法 |
| 目录合规 | 检查 iOS 仓库是否含 `.kt` | 0 个，未复制 Android 代码 |

## F. 未完成事项

1. **真实编译验证**：需要把仓库推到 GitHub 并触发 Actions（`workflow_dispatch`），按日志修复第一轮错误。
2. **AIM Go Core 静态库**：需要 macOS + Go + 私有仓库访问权限（`AIM_SDK_REPO_TOKEN`）才能产出 `libaim_sdk.a`。
3. **媒体平面**：依赖 SDK-GAP-01 修复；修复后还需真机验证摄像头/麦克风/音频路由。
4. **PushKit + CallKit 端到端**：需 Apple Developer 账号、VoIP 证书、真实 iPhone、服务端按 VoIP 规则推送。
5. **账户中心真机登录**：需在 Logto 登记 iOS 回调 URI。
6. **签名 IPA**：需 `APPLE_CERTIFICATE_BASE64` 等 5 个 Secrets。
7. 未迁移子功能：全局搜索、聊天设置（字体/背景）、存储设置、帮助/法务、权限说明页、App 更新、通话最小化小窗、声音提示、表情选择面板、媒体转发。

## G. 最终状态

```
AIM_IOS_BUILD_BLOCKED
```

判定依据（按要求：只有功能全部迁移 + 自动化构建通过 + 无隐藏 Fake 才能 COMPLETE）：

- 功能迁移未达 100%（部分完成/未完成项见 B、F）；
- 自动化构建**从未运行**，代码未经编译器验证；
- LiveKit 媒体平面被 SDK 缺口阻塞。

未使用 Fake 实现这一点是成立的：无 Mock Repository、无假数据、无模拟消息、无伪造 IPA。
本地已完成可离线完成的全部工作（工程骨架、43 个源文件、42 个单测用例、CI 工作流、文档、缺口清单），
剩余阻塞全部是「必须有 macOS / Apple 账号 / SDK 修复 / 服务端确认」的外部条件。

按任务要求，本次工作到此停止，不进入新的开发阶段。
