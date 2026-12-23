# Android 功能核对与 iOS 对齐（2026-12-23）

对照对象：`D:\temp\im\chat`（Android，`86741b7`，版本 27.0.2-beta）↔ `chat-ios`（main）。
口径：只有「iOS 也有入口、也走真实数据」才算对齐；缺口分三类——**本轮已补**、
**需 SDK/服务端支持**、**平台差异不需要照搬**。

## 1. 本轮补齐（已实现）

| 能力 | Android | iOS 落点 |
| --- | --- | --- |
| 全局搜索（好友 / 群 / 会话） | `feature/search` | `Features/Search/GlobalSearchView.swift`，消息页左上放大镜 |
| 聊天设置（背景 / 听筒模式 / 清空本机记录） | `ChatSettingsScreen` | `Features/Me/PreferencesViews.swift` → `ChatSettingsView` |
| 字体大小 + 关怀模式 | `FontSizeScreen`（0.85~1.3，关怀 130%） | `FontSizeView` + `RootView` 的 Dynamic Type 档位 |
| 存储空间明细与清理 | `StorageSettingsScreen` | `StorageSettingsView`（语音 / 图片视频 / 其它） |
| 帮助与反馈 | `HelpSettingsScreen` | `HelpView`（5 条 FAQ + 复制邮箱 / 发邮件） |
| 用户协议 / 隐私政策 | `LegalScreen` | `Core/LegalTexts.swift` + `TermsView` / `PrivacyPolicyView` |
| 权限管理 | `PermissionSettingsScreen` | `PermissionSettingsView`（相机 / 麦克风 / 相册 / 通知实时状态 + 跳系统设置） |
| 从账户中心同步资料 | `ProfileViewModel.syncFromAccountCenter` | `AuthRepository.syncProfileFromAccountCenter` + 账号与安全页入口 |
| 发现页管理 | `DiscoveryManageScreen`（扫一扫开关） | `DiscoveryManageView`，`DiscoveryView` 按开关渲染 |
| 通话记录单条删除 | 长按删除 | `CallHistoryView` 左滑删除 + `CallHistoryStore.remove(callID:)` |
| 允许打开明文网页 | `GeneralSettingsScreen` | 通用 → 网络与网页（开关持久化） |

## 2. 仍缺（需要 SDK / 服务端 / 平台能力）

| 能力 | Android 实现 | iOS 现状 | 缺什么 |
| --- | --- | --- | --- |
| 消息全文搜索 | Android 也仅本地过滤，标注「暂不支持全文搜索」 | 同上，仅搜标题 | AIM Server 无消息搜索接口 |
| 聊天内「查找聊天记录」 | `ChatScreen` 内搜索当前会话 | 未实现 | 同上；且 iOS 侧消息只按页拉取，无本地索引 |
| 多选 + 批量转发 / 批量删除 | `ChatScreen` 多选态 | 单条长按菜单（复制/引用/转发/撤回/删除/重发） | 纯 UI 工作，未在本轮范围 |
| 位置消息发送 | 地图选点后发送 `locationElem` | 只解析与展示，无发送入口 | 需要地图 SDK 与选点页 |
| 名片消息发送 | 选好友后发送 `cardElem` | 只解析与展示 | 需要好友选择器（数据已具备） |
| 群通话邀请成员 | `GroupCallPicker` + `inviteToGroupCall` | 无入口 | SDK 已有 `inviteToGroupCall`，只缺 UI |
| 通话最小化（浮窗） | `CallScreen` 最小化 | 通话为全屏 cover | iOS 需要画中画 / 浮窗方案，成本高 |
| 应用内更新 | `AppUpdate` 拉服务端版本 | 无 | iOS 只能走 App Store，不做侧载 |
| 浏览器内核 | WebView + 下载 / 权限拦截 / 明文告警 | SFSafariViewController | 平台差异：系统浏览器更安全，不照搬 |

## 3. 平台差异（不照搬）

- **浏览器**：Android 用 WebView 自建（需要下载、权限拦截、明文风险提示）；iOS 用
  `SFSafariViewController`，Cookie/隐私隔离由系统托管，同时满足「不用 WebView 套壳业务页」的约束。
- **通知**：Android 常驻前台服务 + 自建通道；iOS 只能本地通知（进程存活）或 APNs（需服务端）。
- **更新**：Android 可自更新 APK；iOS 必须走 App Store。
- **返回键 / 权限模型**：iOS 无返回键、权限一次性授权，相关交互不迁移。

## 4. 怎么验

```bash
# 结构 + 图标 + workflow 脚本
bash scripts/local-check.sh

# 只看工程能否编译（macOS）
xcodebuild -project build/ChatIOS.xcodeproj -scheme ChatIOS -sdk iphonesimulator build
```

CI 的 `gate` job 会跑 `scripts/check-icons.py` 与 SDK 包校验；`build` job 负责编译与单测，
所以新增页面一旦有类型错误，会在 `build` 阶段红掉，不会带到 `archive`。
