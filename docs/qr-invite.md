# 二维码 / 邀请（QR Invite）

对标 Android 端 `feature/qr`：个人二维码、群二维码、扫码后先确认再添加/入群。
所有邀请逻辑都在 **AIM SDK Core** 里（`im.*Invite` 系列方法），iOS 只做展示与透传，
不在 Swift 里生成 token、也不自行判断邀请是否有效。

## 1. 组件

| 文件 | 职责 |
| --- | --- |
| `ChatIOS/SDK/SDKModels.swift` | `SDKInvite` / `SDKInviteCreate` / `SDKResolvedInvite` 等宽松解码 DTO（兼容 snake_case / camelCase / ID 拼写差异） |
| `ChatIOS/SDK/AIMBackend.swift` | 协议新增 8 个邀请方法 |
| `ChatIOS/SDK/AIMSDKBackend.swift` | 走 `client.core.callRaw("im.xxx")` 的真实实现 |
| `ChatIOS/SDK/AIMUnavailableBackend.swift` | 未链接 SDK 时的显式降级（全部抛 `.closed`，不返回假数据） |
| `ChatIOS/Features/QR/InviteModels.swift` | 展示模型 `QrInvite` / `ResolvedInvite`，有效期、次数、状态文案，配置枚举 |
| `ChatIOS/Features/QR/InviteQrParser.swift` | 邀请链接 / 裸 token 的本地严格校验（与 Core 的 `qr.ParseInviteToken` 同规则） |
| `ChatIOS/Features/QR/InviteStore.swift` | 按登录账号缓存上次的 token（UserDefaults，key 带 userID / groupID） |
| `ChatIOS/Features/QR/InviteService.swift` | 唯一业务入口：创建、刷新、解析、接受、撤销、关系判断、错误文案 |
| `ChatIOS/Features/QR/QRCodeRenderer.swift` | 纠错级 H + 4 模块静区的二维码渲染（白底黑码，720px） |
| `ChatIOS/Features/QR/QRComponents.swift` | 二维码卡片、状态提示条、信息行、保存/分享/复制链接按钮 |
| `ChatIOS/Features/QR/MyQRCodeView.swift` | 我的个人二维码（含刷新二次确认、失效提示） |
| `ChatIOS/Features/QR/GroupQRCodeView.swift` | 群二维码（配置有效期/次数/审核、重新生成、撤销、刷新状态） |
| `ChatIOS/Features/QR/InvitePreviewView.swift` | 扫码或点链接后的确认页（resolve → 关系判断 → accept） |

入口：

- 发现 → 扫一扫：命中合法邀请链接 / 裸 token → 打开邀请确认页
- 发现 → 我的二维码、我的 → 头像右侧二维码图标：个人邀请二维码
- 群详情 → 群二维码：群邀请二维码

## 2. SDK 契约

方法名与参数（`AIMSDKBackend` 直接透传给 Go Core）：

| 方法 | 参数 | 返回要点 |
| --- | --- | --- |
| `im.createFriendInvite` | 无 | `token` / `uri` / `invite{...}` / `reused` / `revokedOld` |
| `im.refreshFriendInvite` | 无 | 同上（旧邀请作废） |
| `im.createGroupInvite` | `groupID`、`expireSeconds`（0=永久）、`usageLimit`（0=不限）、`approvalRequired` | 同上 |
| `im.resolveInvite` | `token`（或完整链接） | `inviteType`、`inviteStatus`、`user{}`/`group{}`、`approvalRequired`、`expireAt`、`usageLimit`、`remainingUses` |
| `im.acceptFriendInvite` | `token`、`reqMsg` | `status`、`targetUserID`、`needApproval` |
| `im.acceptGroupInvite` | `token`、`reqMsg` | `status`、`groupID`、`needApproval` |
| `im.revokeInvite` | `inviteID` | `revoked` |
| `im.getInviteList` | `page`、`pageSize`、`inviteType`、`status` | `total`、`list[]` |

Swift 侧写成：`try await backend.createFriendInvite()`（返回 `SDKInviteCreate`），
业务层再转成 `QrInvite`（`QrInvite(create:)` 会把 `uri` 归一化成
`https://im.alsoapp.com/invite/<token>/`，缺 token 直接报错而不是给出空二维码）。

## 3. 邀请链接规则

- 只接受 `https`，域名白名单：`im.alsoapp.com`、`aim.alsoapp.com`、`www.alsoapp.com`、`alsoapp.com`
- 路径必须是 `/invite/<token>`，最多一个尾斜杠
- token 是 43 位 Base64URL
- 拒绝 `aim-qr://`、`aim://`、`http://`、端口、userinfo、额外路径
- 本地校验只用于尽早拦掉垃圾二维码；真实状态（过期、撤销、次数、审核）一律由 `im.resolveInvite` 决定

## 4. 二维码内容与分享

- 二维码内容是邀请短链，不是 `aim://user/<userID>`；旧的 user scheme 仅作为扫码输入的兼容分支保留
- 渲染：纠错级 `H`、4 模块静区、白底黑码、720px（`QRCodeRenderer.image(for:)`）
- 保存到相册：`UIImageWriteToSavedPhotosAlbum`（需要 `NSPhotoLibraryAddUsageDescription`）
- 分享图片：`ShareLink(item: Image(uiImage:))`
- 复制链接：把邀请短链放进 `UIPasteboard`

## 5. 错误文案

`InviteService.describe(_:)` 按 SDK 业务码翻译（与 Android `QRRepository.describeError` 一致）：

| 码 | 文案 |
| --- | --- |
| 1901 | 邀请不存在或链接无效 |
| 1902 | 邀请已过期，请联系对方重新生成 |
| 1903 | 邀请已被撤销，请联系对方获取新的二维码 |
| 1904 | 邀请使用次数已用完 |
| 1905 | 仅群主或管理员可以生成群二维码 |
| 1906 | 邀请对应的用户或群不存在 |
| 1907 | 已有待处理的好友申请，请勿重复发送 |
| 1908 | 你已经是该群成员 |
| 1909 | 群成员已满，暂时无法加入 |
| 1910 | 你已被禁止加入该群 |
| 1301 / 1304 | 不能添加自己为好友 / 你们已经是好友 |
| 4001 | 邀请链接格式无效 |

## 6. 验证

```bash
scripts/local-check.sh                     # 含 InviteModels / InviteQrParser / InviteStore 类型检查
xcodebuild test -scheme ChatIOS ...        # InviteQrTests：解析、文案、配置默认值
```

`Tests/AimIOSTests/InviteQrTests.swift` 覆盖：官方链接与裸 token、四种白名单域名、
尾斜杠、纯路径形式、`aim-qr://` / `aim://` / `http://`、非白名单域名、端口、userinfo、
非法路径与非法 token、有效期/次数/状态文案。
