# AIM SDK / 服务端能力缺口清单

原则：Swift 侧**不允许**为了绕过缺口而伪造 SDK 能力。下面每一项都标注了当前 iOS 的处理方式
（显式报错 / 明确降级 / 不做入口），以及建议的 SDK 补充方案。

依据：`aim-core-sdk/bindings/unified/{protocol.go,core.go}` 的方法清单、`platforms/ios/Sources/AIMSDK/*.swift` 的公开 API。

---

## SDK-GAP-01（已解决：上游已合并）`AIMMediaEngine` 没有 public init —— LiveKit 媒体平面无法挂载

- 现象：`AIMSDK` 里 `public final class AIMMediaEngine: NSObject` 只有内部默认 init，
  调用侧无法 `AIMMediaEngine()`；而 `AIMClient.setMediaEngine(_:)` 的参数类型就是它。
  SDK 内部也没有任何地方创建该引擎。
- 影响：`rtc.startCall` 等信令可用，但媒体（麦克风采集、摄像头、远端渲染、音频路由）无法接通。
- 现状：上游 `aim-sdk-core` 已加 `public override init()`（`sdk/Sources/AIMSDK/AIMMediaEngine.swift`），
  本仓库不再打本地补丁；`ChatIOS/SDK/AIMSDKBackend.swift` 负责创建引擎并 `setMediaEngine`。
  父类 `NSObject`、`@unchecked Sendable`、全部存储属性都有默认值，`override init` 安全；
  `AIMCore.setMediaEngine` 会注入 `coreHandle` 并注册命令回调，生命周期随 `AIMClient.close()` 释放。
- 未验证：真实设备上的媒体通路（需要真机 + 签名后的 IPA）。

## SDK-GAP-02（P1）消息转发 / 合并转发缺少接口

- 现状：协议只有 `im.sendMessage`（需要重新构造草稿），没有 `im.forward`。
- 影响：iOS 只做了「文本转发」（把文本作为新消息发送）；图片/视频/文件/合并转发需要重新上传媒体，
  与 Android 的转发语义不完全一致。
- 建议：`im.forwardMessage{conversationIDs:[], clientMsgIDs:[]}`，由 Core 直接复用服务端消息体。

## SDK-GAP-03（P2）无全局消息搜索（会话内检索已用本地翻页实现）

- 统一协议没有 `im.search`：Core 的 `SearchLocalMessages` 只存在于 legacy `aim_sdk` 层，
  且是 callback 式 API，统一绑定（`aim_unified_call`）没有把它包成同步方法，`im.invoke` 传 nil 回调也调不通。
- 现状做法：`AIMSDKBackend.searchHistory` 按游标翻 `im.history`（读本地消息库）后在客户端过滤，
  单会话内可离线检索（`ChatSearchView`），扫描上限 300 条、结果上限 200 条。
- 影响：跨会话全文搜索仍需逐会话翻页，代价不可接受，因此没有做。
- 建议：Core 在统一层补 `im.searchMessages{keyword, conversationID?, pageIndex, count}`，
  直接复用 `core.Conversation.SearchLocalMessages`（同步返回 `SearchLocalMessagesCallback`）。

## SDK-GAP-04（P2）服务端删除消息缺失

- 协议只有 `im.clearConversation`（清会话）与 `im.revokeMessage`（撤回）。
- 影响：iOS 的「删除」只删本地展示；Android 同样受此限制（`deleteNotification` 只能被动解析）。
- 建议：`im.deleteMessage{conversationID, clientMsgID}`（单端/多端语义需服务端定义）。

## SDK-GAP-05（P2）单条消息已读回执缺失

- 只有 `im.markConversationRead`（会话级已读），没有消息级 read receipt 查询。
- 影响：iOS 不展示「已读/未读」对端状态，只维护未读计数——不伪造已读。

## SDK-GAP-06（P2）无上传进度 / 无下载接口

- `im.uploadFile` 是同步返回 URL，没有进度事件；没有 `im.downloadFile`。
- 当前处理：iOS 上传时只显示不确定态进度（ProgressView 转圈），文件下载用系统/URLSession 直连媒体 URL，
  不绕过服务端签名校验（URL 由服务端签发）。
- 建议：上传进度事件 `im.message.upload_progress`；或提供 `im.uploadFileStream`。

## SDK-GAP-07（P3）`im.sendText` 仅支持单聊

- 群聊文本必须走 `im.sendMessage` + `OutgoingMessageDraft{type:"text"}`。
- 当前处理：`AIMSDKBackend.sendText` 对群聊自动改走草稿路径（同一 Core 能力，非伪造）。

## SDK-GAP-08（P3）群内昵称 / 群备注无接口

- `im.groupMembers` 只返回 nickname/roleLevel/joinTime/muteEndTime，无「我在本群的昵称」与好友群备注。
- 当前处理：iOS 未提供群昵称编辑入口（Android 的 `GroupRemarkStore` 只是本地备注，未迁移）。

## SDK-GAP-09（P3）表情商店 / 贴纸列表无接口

- 只能解析 `customElem{customType:"sticker",url}`。
- 当前处理：iOS 能渲染对方发来的贴纸，但没有表情面板（无列表接口，不自造素材）。

## SDK-GAP-10（P3）音频会话状态无对外回调

- `AIMMediaEngine` 内部管理 `AVAudioSession`，外部拿不到 interruption / route change 事件，
  CallKit 侧的音频路由切换只能依赖系统行为。
- 建议：导出 `media.audioSessionChanged` 事件。

## SDK-GAP-11（已解决，2026-12-22）iOS 包分发方式需调整为 XCFramework

- 原状：上游 `platforms/ios/Package.swift` 用 `linkerSettings: .unsafeFlags(["-L", <绝对路径>/build/ios", "-laim_sdk"])`，
  SwiftPM 不允许远程依赖使用 `unsafeFlags`，绝对路径也不可移植；也没有预编译产物，App 构建要自己编 Go。
- 现状：上游 CI 直接产出发布包（`Package.swift` 用 `.binaryTarget(name: "AIMCore", path: "AIMCore.xcframework")`，
  `module.modulemap` 不含 `link "aim_sdk"`），本仓库 `sdk/` 原样使用该包，App 侧不再编译 Go Core。
  上游改动见 `sdk/VENDORED.md` 的来源表。

## SDK-GAP-12（已解决，2026-12-22）iOS 二进制产物本身不合法

- 期望：可用 `libaim_sdk.a`（静态）或 XCFramework，含 iOS device 切片。
- 原状（`aim-sdk-ios-dylib.zip`，SDK 仓库 workflow run `50850383991`，commit `d36266c`）：

  | 检查 | 期望 | 实测 |
  | --- | --- | --- |
  | 类型 | 静态库/合法 iOS 库 | `MH_DYLIB`（动态库） |
  | `LC_BUILD_VERSION.platform` | 2（iOS） | **1（macOS）** |
  | 架构 | arm64 device（+ simulator） | 仅 arm64 device |
  | 最低系统 | ≥16.0 | 11.0（macOS 默认） |
  | 导出符号 | `aim_unified_*` | ✅ 齐全 |

  成因：cgo 交叉编译时 `CGO_CFLAGS/CGO_LDFLAGS` 只给了 `-isysroot` 和 `-arch`，没有 `-target`，
  clang 按宿主 macOS 目标链接，于是产物是"拿 iOS SDK 头文件编出来的 macOS 动态库"。
- 现状：SDK 仓库已改为按切片显式 `-target <arch>-apple-ios16.0[-simulator]` + `-buildmode=c-archive`
  构建，并产出官方发布包（`aim-sdk-ios-<version>.zip`，内含 `AIMCore.xcframework`、
  `Package.swift`、`Sources/`、`build-info.json`、`SHA256SUMS`、官方校验器）。
  本仓库 `sdk/` 就是该发布包的原样副本，不再手改源码、不再需要 App 侧编译 Go Core。
  校验入口：`python3 scripts/inspect-sdk.py sdk`（内部调用 `sdk/verify-artifact.py`）。

---

## 非 SDK 的依赖项（同样影响 iOS）

| 编号 | 依赖 | 影响 | 建议 |
| --- | --- | --- | --- |
| EXT-01 | Logto 需为 iOS 注册 Native App，并登记 `com.alsoapp.aim.auth.logto://callback` | 真机登录会因 redirect_uri/client 不匹配失败 | 在 Logto 控制台新增 iOS 应用（或复用 client 但加 redirect URI） |
| EXT-02 | 服务端 `/auth/qr/scan`、`/auth/qr/confirm` 请求体字段（`qr_code`/`ticket`、`qr_login_id`/`action`） | 扫码登录可能 400 | 以服务端 OpenAPI 为准核对 |
| EXT-03 | Apple Developer 账号 + APNs VoIP 证书 + PushKit entitlement | 后台来电无法端到端验证 | 需真实 Team 与设备 |
| EXT-04 | LiveKit Token 由服务端签发 | 客户端不持有 apiKey/secret（已遵守） | 保持现状 |
