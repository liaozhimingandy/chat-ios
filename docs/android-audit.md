# Android 客户端审计（功能基准）

审计对象：`D:\temp\im\chat`（Kotlin + Jetpack Compose，约 200 个 `.kt`）。
包名 / applicationId：`com.alsoapp.im`。

## 1. 模块结构

| 模块 | 职责 |
| --- | --- |
| `app` | Application、MainActivity、四个 Tab 宿主、扫码/二维码页、全局 ViewModel |
| `core/model` | 领域模型、消息内容编解码（`MessageContent.kt`）、Outbox、撤回策略 |
| `core/aim-sdk` | **AIM SDK 桥接层**：会话/消息/联系人/群组/媒体/通话仓库、认证、事件适配 |
| `core/storage` | `SettingsStore`、`SessionVault`、`DeviceIdentity`、`StorageConfig` |
| `core/common` | 格式化、拼音排序、链接解析、声音/语音播放、通话音频与通知按钮、二维码协议 |
| `core/design` | Compose 设计系统：颜色/字号/间距、气泡、下拉刷新、富文本 |
| `core/navigation` | 链接跳转策略与路由 |
| `core/notification` | 通知渠道、聚合与跳转 |
| `core/rtc` | `CallRepository`、前台服务、`CallStateRules` |
| `feature/*` | auth / conversations / chat / contacts / calls / discovery / profile / search / browser |

## 2. 关键代码位置

| 能力 | 位置 |
| --- | --- |
| SDK 生命周期与调用 | `core/aim-sdk/.../AimSdkManager.kt` |
| 认证（Logto → AIM Token） | `core/aim-sdk/.../AuthRepository.kt`、`LogtoAuthManager.kt`、`AimAuthApi.kt`、`AimTokenBrokerApi.kt`、`LogtoProfile.kt` |
| TLS / 证书 | `core/aim-sdk/.../AimTls.kt` |
| SDK 事件解析 | `core/aim-sdk/.../event/{AimSdkEventAdapter,AimSdkEvent,AimSdkCallbackModels,AimSdkError}.kt` |
| 会话 / 消息 | `core/aim-sdk/.../{ConversationRepository,MessageRepository,MediaRepository}.kt` |
| 联系人 / 群组 | `core/aim-sdk/.../{ContactRepository,GroupRepository,GroupAvatarRepository,GroupDissolvedRegistry}.kt` |
| 通话 | `core/rtc/.../{CallRepository,CallStateRules,CallForegroundService}.kt` |
| 本地存储 | `core/storage/.../{StorageConfig,SessionVault,SettingsStore,DeviceIdentity}.kt` |
| 消息内容编解码 | `core/model/.../MessageContent.kt`、`Outbox.kt`、`MessageRevokePolicy.kt` |
| 通知 | `core/notification/.../NotificationCoordinator.kt`、`core/common/.../CallActionReceiver.kt` |
| 应用内浏览器 | `feature/browser/.../*`（WebView + 下载 + scheme 守卫 + 权限拦截） |
| 全局搜索 | `feature/search/.../SearchViewModel.kt` |

## 3. 启动与导航

- `AimApplication` 初始化存储、设置、事件总线、通知渠道；`MainActivity` 承载 Compose 根。
- 底部四个入口：**消息**（`feature/conversations`）、**通讯录**（`feature/contacts`）、
  **发现**（`feature/discovery`）、**我的**（`feature/profile`）。没有独立「通话」Tab；
  通话记录在「我的 → 通话记录」（`feature/calls/CallHistoryScreen.kt`）。
- 登录页 `feature/auth/AuthScreen.kt`；扫码 `app/.../ScanScreen.kt`、`QrScreens.kt`。

## 4. 认证与设备

1. 账户中心（Logto，OIDC + PKCE）拿到身份令牌；
2. `POST /auth/logto/exchange` 换取 AIM `access_token` / `refresh_token`（携带 device_id/device_type/device_name/platform/os_version/app_version）；
3. `POST /auth/token/refresh` 续期；`GET /auth/devices`、`POST /auth/devices/{id}/revoke`、`POST /auth/logout-all` 管理多设备；
4. 二维码登录：`POST /auth/qr/scan`、`POST /auth/qr/confirm`（approve/reject）；
5. Debug 环境有本地 Token Broker（`POST /api/login`、`/api/register`）。
6. platformID 从 AIM Token 的 `PlatformID` claim 读取；会话按账号隔离（`SessionVault` + `StorageConfig`），
   设备 ID 首次安装生成并持久化（`DeviceIdentity`）。

## 5. SDK 接入方式

- Android **直接使用 AIM SDK 的 Java 绑定产物**（`core/aim-sdk` 内部只做协议封装与事件翻译），
  不在 Kotlin 侧重写消息/群组/通话业务逻辑。这一点是 iOS 迁移的前提：iOS 同样必须走 SDK 产物，
  不允许在 Swift 重写业务逻辑。
- 事件统一经 `AimSdkEventAdapter` 解析成领域事件（`sdk.login`、`im.message.*`、`im.conversation.*`、
  `im.friend.*`、`im.group.*`、`rtc.*`）。

## 6. 消息能力清单（以代码为准）

- 会话列表：置顶、免打扰、未读数、删除会话、标已读、草稿。
- 消息类型：文本、表情（customElem + sticker）、图片、语音、视频、文件、位置、引用回复、合并转发、名片。
- 状态：发送中/已发送/发送失败（Outbox 重试）、已读回执、撤回（`MessageRevokePolicy` 判定可撤回）。
- 操作：复制、转发（文本/单条）、引用、删除本地、撤回、长文本展开。
- 历史：分页拉取（`im.history`），离线消息与 online-only 消息分别处理，多设备去重依赖 clientMsgID。

## 7. 联系人与群组

- 好友列表（拼音分组、备注、置顶）、新的朋友（申请处理）、添加朋友、好友资料、拉黑/解除。
- 群列表、群资料（公告、简介、群主转让、成员角色）、创建群、邀请、踢人、退群、解散、群头像。
- 群被解散有 `GroupDissolvedRegistry` 兜底；群备注 `GroupRemarkStore` 本地存储。

## 8. 通话

- `CallRepository` 管理状态机（呼出/呼入/接通/结束/重连），`CallStateRules` 约束状态迁移；
- 通话中以前台服务保持存活，通知栏提供接听/挂断按钮（`CallActionReceiver` + `CallAudioController`）；
- 多人通话上限由服务端配置返回，客户端不下发上限；
- 通话记录落库并在「我的 → 通话记录」展示；通话页支持最小化（小窗/返回不挂断）。

## 9. 媒体与附件

拍照（`CaptureScreen`）、相册、语音录制（`AimVoicePlayer`）、视频选择与播放、文件选择与下载、
图片预览（`ImagePreview`）、上传失败重试；URL 由服务端媒体接口 + RustFS 返回（`MediaUrl`）。

## 10. 我的 / 设置

`ProfileScreen` 及子页：个人资料、账号与安全、登录设备、隐私设置、通知设置、聊天设置、字体大小、
存储设置、权限设置、通用设置、黑名单、帮助、关于（含 App 更新检查 `AppUpdate`）、扫码登录确认（`ScanLoginScreen`）、
服务器配置（Debug）。

## 11. 其他平台能力

- 内置浏览器（`feature/browser`）：WebView、下载管理、JS/文件/权限拦截、scheme 守卫、菜单与多窗口。
- 二维码：扫描 + 展示（`QrProtocol`）。
- 链接解析与跳转策略（`LinkTextParser`、`LinkRouter`、`LinkOpenStrategy`）。
- 声音提示（`AimSoundPlayer`）、系统通知与通话通知。
- 网络状态（`NetworkStatus`）。

## 12. 本地存储

- 消息/会话数据库由 AIM SDK 维护；App 侧另有 `SettingsStore`（DataStore）、`SessionVault`（加密会话）、
  设备 ID、群备注、通话记录、Outbox。
- 账号隔离通过 `StorageConfig` 的 per-account 目录实现。

## 13. 已实现但未完全暴露 / 仍有缺陷

- 合并转发：内容解析已支持，但服务端能力受限，UI 有 `CapabilityNotes` 提示。
- 全局搜索（`feature/search`）：只有会话内/会话列表搜索入口，未做全量消息检索 UI。
- App 更新：仅有检查与提示，未接应用商店。
- 通话前台服务在部分 ROM 上可能被系统杀掉（无厂商白名单适配）。

## 14. 构建变体与环境

- `debug`：API `https://api.aim.alsoapp.com`、WS `wss://ws.aim.alsoapp.com`，生产域名禁止明文回退（network security config）。
- `release`：API `https://api.aim.alsoapp.com`、WS `wss://ws.aim.alsoapp.com`、文件 `https://file.aim.alsoapp.com`、RTC `https://rtc.aim.alsoapp.com`。
- `debug` 源集含 `PreviewEntry`（预览/调试入口），`release` 为空实现。

## 15. 测试现状（Android）

- 单元测试：`core/model`（内容编解码、撤回策略、Outbox）、`core/common`（格式化、链接、二维码、LoginTicket）、
  `core/aim-sdk`（会话本地逻辑、事件解析、协议审计）、`feature/browser`、`feature/profile`。
- 仪器测试：主流程冒烟、下拉刷新、SDK 离线恢复、聊天媒体与通话 UI、来电 UI、通知资源。
