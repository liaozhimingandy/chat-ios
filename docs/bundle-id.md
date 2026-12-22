# 包名与标识约定

统一目标：**`com.alsoapp.aim`**。iOS 端所有对外可见的标识都以 bundle id 为唯一来源，其余全部由它派生，
避免出现"包名换了、回调 scheme 还是旧的"这类只在真机上才炸的问题。

## 1. 当前取值

| 位置 | 值 | 定义处 |
| --- | --- | --- |
| App Bundle ID | `com.alsoapp.aim` | `project.yml` → `targets.ChatIOS.settings.base.PRODUCT_BUNDLE_IDENTIFIER` |
| 单测 Bundle ID | `com.alsoapp.aim.tests` | `project.yml` → `targets.ChatIOSTests` |
| OIDC 回调 scheme | `com.alsoapp.aim.auth.logto` | `Info.plist` / `Info-Debug.plist` 的 `CFBundleURLSchemes` 写作 `$(PRODUCT_BUNDLE_IDENTIFIER).auth.logto`；运行时由 `AppConfig.authURLScheme` 计算 |
| OIDC Redirect URI | `com.alsoapp.aim.auth.logto://callback` | `AppConfig.logtoRedirectURI`（= scheme + `://callback`） |
| Keychain service | `com.alsoapp.aim` | `ChatIOS/Storage/Keychain.swift` |
| APNs Topic | 同 Bundle ID（`com.alsoapp.aim`） | 由签名配置决定，无需单独维护 |
| CI 覆盖变量 | `APPLE_BUNDLE_ID`（可选） | `.github/workflows/ios-build.yml`，仅用于签名打包 job，默认回退 `com.alsoapp.aim` |

## 2. 派生规则

```
bundle id           = com.alsoapp.aim
auth scheme         = <bundle id>.auth.logto        = com.alsoapp.aim.auth.logto
redirect uri        = <auth scheme>://callback      = com.alsoapp.aim.auth.logto://callback
```

- plist 里不写死字符串，用 `$(PRODUCT_BUNDLE_IDENTIFIER).auth.logto`，由 Xcode 在打包时替换；
- Swift 侧也不写死，`AppConfig.authURLScheme` 从 `Bundle.main` 的 `CFBundleIdentifier` 派生；
- 两边算法一致，所以**改包名只需改 `project.yml` 一处**，scheme 与回调地址自动跟随。

## 3. 改包名的完整步骤

1. 改 `project.yml`（以及 `project-sdk.yml`，如果维护两份 spec）里的 `PRODUCT_BUNDLE_IDENTIFIER`；
2. 若新包名与旧包名不构成"同一前缀 + 后缀"关系，`Keychain.swift` 的 `service` 同步改（本次已是 `com.alsoapp.aim`，无需改动）；
3. 在 Logto 控制台为 iOS Native App 新增 Redirect URI：`<新 bundle id>.auth.logto://callback`（旧的可以保留一段时间，方便灰度）；
4. 重新生成工程并构建，确认打包后的 `Info.plist` 里 `CFBundleIdentifier` 与 `CFBundleURLSchemes` 都是新值；
5. CI 的 `Note signing status` 会打印 `bundle-id.txt`，可直接核对。

## 4. Logto 控制台依赖

真机登录走 `ASWebAuthenticationSession`，回调 scheme 必须与 Logto 登记的 Redirect URI 逐字符一致，否则登录成功后无法回到 App。
**当前登记值应为 `com.alsoapp.aim.auth.logto://callback`**；若控制台还是旧的 `com.alsoapp.im.auth.logto://callback`，
表现为登录页走完、App 不回调，需要在控制台补登记（见 `docs/sdk-gaps.md` EXT-01）。

## 5. 尚未统一的部分

Android 客户端（仓库 `D:\temp\im\chat`）当前的 `applicationId` / `namespace` 仍是 `com.alsoapp.im`，
与 iOS 的 `com.alsoapp.aim` 不一致。Android 侧改造需要同步 Kotlin 包路径、`AndroidManifest`、
deep link scheme 与各家 SDK 的初始化参数，属于独立改动，未包含在本次 iOS 调整中。
