# 功能迁移对照表（Android → iOS）

状态口径：

- **已完成**：逻辑与 UI 均已实现，走真实 SDK / 真实接口，无假数据。
- **部分完成**：主链路已实现，但缺少 Android 的某些子能力，或需服务端/真机才能闭环。
- **阻塞**：受 SDK 缺接口、服务端能力或 Apple 账号/真机限制，代码里显式报错或明确降级，不伪造。
- **未完成**：尚未实现。

> 全表均不含 Mock Repository / Fake API：SDK 未链接时 App 走 `AIMUnavailableBackend`，
> 每个调用都抛 `AimError.closed(...)` 并在 UI 显示「IM 能力未就绪」。

## 1. 应用骨架

| Android | iOS | 状态 |
| --- | --- | --- |
| `AimApplication` / `MainActivity` | `App/ChatIOSApp.swift`、`App/RootView.swift` | 已完成 |
| 依赖注入 / 全局状态（`AppViewModel`） | `App/AppEnvironment.swift`（组合根 + 事件泵 + 角标） | 已完成 |
| 四 Tab：消息/通讯录/发现/我的 | `RootView.MainTabView`（原生 TabView + badge） | 已完成 |
| 深色/浅色、字体、间距设计系统 | `Components/UIComponents.swift` + 系统语义色 | 已完成 |

## 2. 登录与账号

| Android | iOS | 状态 | 说明 |
| --- | --- | --- | --- |
| Logto 登录（`LogtoAuthManager`） | `Auth/LogtoAuthClient.swift`（OIDC discovery + PKCE + ASWebAuthenticationSession） | 已完成 | 真机需 Logto 侧注册 iOS 回调 |
| `/auth/logto/exchange` | `Network/AuthAPI.swift` + `Auth/AuthRepository.swift` | 已完成 | |
| Token 刷新 | `AuthRepository.refreshIfNeeded` | 已完成 | 提前 120s 刷新 |
| Token 存 Keychain | `Storage/Keychain.swift`、`SessionStore.swift` | 已完成 | |
| 账号列表 / 切换 / 移除 | `LoginView`、`SettingsViews`、`AuthRepository.switchTo/forgetAccount` | 已完成 | 每账号稳定 `localAccountID` |
| 设备信息注册 | `Auth/DeviceIdentity.swift` + `DeviceInfoProvider` | 已完成 | deviceID 存 Keychain，重装不变 |
| 登录设备管理 / 远程退出 / 退出其他设备 | `SettingsViews.DevicesView` | 已完成 | |
| 二维码登录（scan/confirm） | `AuthRepository.scanQrLogin/confirmQrLogin`、`DiscoveryView` | 部分完成 | 请求体字段需服务端确认 |
| Debug Token Broker | `LoginView` 调试登录 | 已完成 | 仅 Debug 入口 |
| 退出登录 | `MeView` / `AuthRepository.logout` | 已完成 | 可选清本地数据 |

## 3. 会话与消息

| Android | iOS | 状态 | 说明 |
| --- | --- | --- | --- |
| 会话列表（未读/时间/预览） | `Features/Messages/ConversationsView.swift` | 已完成 | |
| 置顶 / 免打扰 / 删除 / 标已读 | `ConversationsViewModel` + `im.setConversation` 等 | 已完成 | |
| 会话搜索 | `ConversationsView` 搜索栏 | 已完成 | 本地过滤 |
| 单聊会话 | `Features/Chat/ChatView.swift` | 已完成 | 会话 ID 规则 `si_小_大` |
| 群聊会话 | 同上 | 已完成 | `sg_<groupID>` |
| 文本消息 | `ChatViewModel.sendText` | 已完成 | 乐观插入 + 失败重试 |
| 消息发送状态 / 失败重试 | `Outbox` 等价实现（messages + resend） | 已完成 | 不阻塞 UI |
| 图片消息 | `PhotoPicker` → `im.uploadFile` → `sendMessage(image)` | 已完成 | |
| 语音消息 | `VoiceRecorder`/`VoicePlayer` + `sendMessage(sound)` | 已完成 | AVFoundation |
| 视频消息 | 相册选择 → 上传 → `sendMessage(video)`，`VideoPlayer` 播放 | 已完成 | |
| 文件消息 | `DocumentPicker` → 上传 → `sendMessage(file)` | 已完成 | |
| 表情消息 | `MessageContent.sticker` + `MessageRow.stickerBubble` | 部分完成 | 展示已实现；表情面板（选择器）未做 |
| 位置 / 名片消息 | 仅解析与占位展示 | 部分完成 | Android 也仅解析层支持 |
| 引用回复 | `ChatViewModel.replyTarget` + `quoteElem` | 已完成 | |
| 转发 | 文本转发（转发选择器） | 部分完成 | 媒体转发依赖 SDK 合并/转发接口，未实现 |
| 撤回 | `im.revokeMessage` + `MessageRevokePolicy` 判定 | 已完成 | |
| 删除本地消息 | `ChatViewModel.delete` | 已完成 | |
| 已读回执 / 标已读 | `im.markConversationRead` | 已完成 | |
| 历史分页 | `im.history` 向上翻页 | 已完成 | |
| 离线 / 多设备消息同步 | 事件 pump（`im.message.offline` 等）+ clientMsgID 去重 | 部分完成 | 逻辑就绪，需真机连服务端验证 |
| 未读计数 | `AppEnvironment.refreshBadges` | 已完成 | |
| 草稿 | `im.setConversationDraft` + `ChatView.saveDraft` | 已完成 | |
| 消息长按菜单（复制/引用/撤回/删除/转发） | `MessageRow` contextMenu | 已完成 | |
| 全局消息搜索 | — | 未完成 | Android 侧为 `feature/search`，iOS 暂未做 |
| 合并转发 | 解析 + 占位展示 | 部分完成 | 服务端能力受限（Android 亦然） |

## 4. 联系人 / 群组

| Android | iOS | 状态 |
| --- | --- | --- |
| 联系人列表（拼音分组、字母索引） | `ContactsView` + `ContactsViewModel`（`Collation` 排序） | 已完成 |
| 新的朋友 / 申请处理 | `FriendRequestsView` + `im.respondFriendApplication` | 已完成 |
| 添加朋友 | `AddFriendView` + `im.addFriend` | 已完成 |
| 好友详情 / 备注 / 删除 | `ContactDetailView` + `im.updateFriend` / `deleteFriend` | 已完成 |
| 黑名单管理 | `BlacklistView` + `im.blacklist/addBlack/removeBlack` | 已完成 |
| 群列表 | `GroupListView` + `im.groups` | 已完成 |
| 群详情 / 公告 / 简介 | `GroupDetailView` + `im.updateGroup` | 已完成 |
| 创建群 / 邀请 / 踢人 / 退群 / 解散 | `CreateGroupView`、`InviteMembersView`、`GroupDetailView` | 已完成 |
| 成员角色 / 转让群主 | `GroupMembersView` + `setGroupMemberRole` / `transferGroupOwner` | 已完成 |
| 群头像 / 群备注（本地） | 头像走 faceURL；群备注未做 | 部分完成 |

## 5. 音视频通话

| Android | iOS | 状态 | 说明 |
| --- | --- | --- | --- |
| 发起语音/视频通话 | `CallManager.start` → `rtc.startCall` | 已完成 | |
| 接听 / 拒绝 / 挂断 | `CallManager.answer/reject/hangup` | 已完成 | |
| 通话计时（以接通为准） | `CallManager` connectedAt 计时 | 已完成 | |
| 通话状态同步 | `rtc.call.*` 事件 + 轮询 `rtc.getState` | 已完成 | |
| 多人通话 | `rtc.group.*` + `CallView` 网格 | 部分完成 | 信令与 UI 就绪；媒体平面受 SDK-GAP-01 阻塞 |
| 通话记录 | `Storage/CallHistoryStore` + `CallHistoryView` | 已完成 | 按账号隔离 |
| 通话最小化 | — | 未完成 | iOS 目前全屏 sheet，未做悬浮小窗 |
| LiveKit 媒体（摄像头/麦克风/渲染/音频路由） | `LiveKitSurface` + `AIMMediaEngine` | 阻塞 | `AIMMediaEngine` 无 `public init`，见 `docs/sdk-gaps.md` |
| CallKit 系统来电界面 | `CallManager.CallKitController` | 部分完成 | 代码就绪，需真机 + VoIP 证书验证 |
| PushKit VoIP 推送 | `CallManager.PushKitController` | 部分完成 | 同上；需服务端按 VoIP 规则推送 |
| 后台来电通知 | `NotificationService` + 本地通知 | 部分完成 | 需真机验证 |

## 6. 媒体与附件

| Android | iOS | 状态 |
| --- | --- | --- |
| 相册选择 / 拍照 | `PhotosPicker`、`CameraPicker`（UIImagePickerController） | 已完成 |
| 语音录制 / 播放 | `VoiceRecorder` / `VoicePlayer`（AVAudioRecorder/Player） | 已完成 |
| 视频选择 / 播放 | `PhotosPicker(video)` + `VideoPlayer` | 已完成 |
| 文件选择 / 上传 | `.fileImporter` + `im.uploadFile` | 已完成 |
| 图片预览 | 全屏预览 sheet | 已完成 |
| 文件下载 / 缓存 | 图片走 AsyncImage 缓存；文件下载未做 | 部分完成 |
| 上传失败重试 | 消息级重发 | 已完成 |

## 7. 我的 / 设置

| Android | iOS | 状态 |
| --- | --- | --- |
| 个人资料（昵称/头像） | `ProfileEditView` + `user.updateSelfInfo` | 已完成 |
| 账号与安全 | `AccountSecurityView` | 已完成 |
| 登录设备 | `DevicesView` | 已完成 |
| 隐私设置 | `PrivacyView` | 已完成 |
| 通知设置 | `NotificationSettingsView` | 已完成 |
| 通用设置 | `GeneralSettingsView`（外观/字体缩放基础项） | 已完成 |
| 黑名单 | `BlacklistView` | 已完成 |
| 关于 AIM | `AboutView` | 已完成 |
| 退出登录 | `MeView` | 已完成 |
| 服务器配置（Debug） | `ServerSettingsView` | 已完成 |
| 聊天设置（字体大小/聊天背景） | — | 未完成 |
| 存储设置 | — | 未完成 |
| 帮助 / 法务 | — | 未完成 |
| 权限说明页 | 权限在系统弹窗申请，无独立说明页 | 部分完成 |
| App 更新检查 | — | 未完成 |
| 扫码登录确认页 | `AuthRepository.confirmQrLogin` 已实现，无独立 UI | 部分完成 |

## 8. 其他平台能力

| Android | iOS | 状态 | 说明 |
| --- | --- | --- | --- |
| 扫一扫 | `DiscoveryView` + `AVCaptureSession` 扫码 | 已完成 | |
| 我的二维码 | `QRCodeRenderer`（CoreImage） | 已完成 | |
| 内置浏览器 | `InAppBrowser`（SFSafariViewController） | 部分完成 | 无下载管理/多窗口/JS 权限拦截（iOS 沙箱限制） |
| 链接识别与跳转策略 | `LinkRouter` + `.browserHost()` + `MessageRow` 链接 | 已完成 | |
| 声音提示 | — | 未完成 | |
| 系统通知 | `NotificationService`（UNUserNotificationCenter） | 已完成 | 前台横幅 + 点击跳会话 |
| 权限申请 | 相机/麦克风/相册/通知，Info.plist 描述齐全 | 已完成 | |
| 应用生命周期 | `ChatIOSApp` scenePhase + SDK lifecycle | 已完成 | |

## 9. 数据与安全

| 要求 | iOS 实现 | 状态 |
| --- | --- | --- |
| 账号数据隔离 | `AppPaths.localAccountDir(localAccountID)`，SDK dataDir 按账号 | 已完成 |
| 稳定 `localAccountID` | `AccountSession.localAccountID` 首次生成后持久化 | 已完成 |
| Token 进 Keychain | `Keychain.swift` + `SessionStore` | 已完成 |
| 切换账号切上下文 | `AuthRepository.switchTo` 重建 SDK 会话 | 已完成 |
| 数据库迁移 | SDK 内部管理；App 侧会话/设置为 JSON 带版本字段 | 部分完成 |
| 不私自改消息结构 | 完全沿用 SDK 的存储与模型 | 已完成 |
