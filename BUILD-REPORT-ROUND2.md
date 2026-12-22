# 第 2 轮：首次真实构建与 SDK 依赖修复 — 交付报告

日期：2026-12-22
仓库：`D:\temp\im\chat-ios`（`origin git@github.com:liaozhimingandy/chat-ios.git`，分支 `main`，**此前零提交**）
最终状态：**`AIM_IOS_CI_BUILD_BLOCKED`** —— 不是 YAML 合法就宣称成功，理由见第 1 节。

---

## 1. 首次 Xcode 编译结果

**没有跑成。** 两个硬性前提都不满足：

| 前提 | 状态 |
| --- | --- |
| 本地 macOS + Xcode | 不具备：本机 Windows，`swift`/`swiftc`/`xcodebuild`/`xcodegen` 均未安装 |
| GitHub Actions 可运行 | 仓库仍是 0 commit、内容全未推送；按约束「不擅自 Push」，需你授权 |

所以本轮**没有任何编译器输出**，也就没有"真实编译错误清单"。任何声称 CI 已通过的说法都是假的。
我能做的是：让第一次推送尽可能一次跑通，并把不可绕过的硬缺陷提前挖出来（见第 6、7 节）。

## 2. Swift 编译错误及修复记录

没有真实日志，本节的"修复"全部是**配置/依赖层**的确定性缺陷，和一处代码层能力缺口：

| # | 问题 | 处理 |
| --- | --- | --- |
| 1 | `project-sdk.yml` 依赖 `AIMSDK_PATH` 指向 SDK 仓库，靠 `unsafeFlags` + 绝对路径链接 `libaim_sdk.a`（SDK-GAP-11） | 改为本地包 `sdk/`，用 `binaryTarget(AIMCore.xcframework)`；`module.modulemap` 移除 `link "aim_sdk"` |
| 2 | `AIMMediaEngine` 无 public init，媒体平面永远挂不上（SDK-GAP-01） | 在 vendored 副本补 `public override init()`；`AIMSDKBackend.open` 真正创建引擎并 `setMediaEngine` |
| 3 | 上一轮 CI 里的 `sdk-framework` job 会现场构建 Go SDK | 按新要求**删除**该 job 与 `scripts/build-aim-staticlib.sh`，改为 `verify-sdk` 只校验产物 |
| 4 | SDK 只有 device 切片时，模拟器单测会链接失败 | 工作流按 `full/device/none` 三态分流：device 态用不链接 SDK 的工程跑单测 |
| 5 | `sdk/` 是 SwiftPM 包，但 `Package.swift` 引用的 `AIMCore.xcframework` 不存在时解析会失败 | 只有在 `verify-sdk` 输出 `device/full` 时才使用 `project-sdk.yml`，否则用 `project.yml` |
| 6 | Debug 显示名/包名不统一 | `com.alsoapp.im` 保持唯一；Debug 显示名改为「AIM 测试版」，Release 仍是「AIM」 |

Swift 源码级别的编译错误（类型、API 误用）只能等第一次 CI 日志，我不做无依据的猜测性修改。

## 3. Debug 构建结果

**未执行**（无 macOS / 未推送）。
工作流已就绪：`xcodebuild build -configuration Debug`，模拟器用脚本自动挑选最新 iOS runtime 的 iPhone，
`CODE_SIGNING_ALLOWED=NO`，日志 `build-debug.log` + `diagnostics-debug.txt`（自动抓 `error:` / `warning:`）。

## 4. Release 构建结果

**未执行**。工作流：`-configuration Release -destination generic/platform=iOS`，无签名。

## 5. 单元测试报告

**未执行**。4 个测试文件、42 个 `test*` 用例（`ConversationIDs`、`MessageContent`、PKCE/RFC7636 向量、
`Formatters`/通话状态规则），全部为纯逻辑、无网络无 UI，理论上可在模拟器跑。
工作流会产出 `build/TestResults.xcresult` 与 `test-summary.txt`。

## 6. XCFramework 依赖结构

目标结构（已落地，缺的只有二进制本身）：

```
sdk/                                  ← 本地 SwiftPM 包 "AIMSDK"
  Package.swift                       ← binaryTarget(AIMCore) + AIMSDK target + LiveKit 2.9.0
  Sources/CAIM/{module.modulemap,include/aim_unified.h}
  Sources/AIMSDK/*.swift              ← vendored（上游 commit d36266c）+ PATCH-01
  AIMCore.xcframework/                ← 缺失：需要 macOS 产出
  VENDORED.md                         ← 来源、唯一改动、更新流程、正确构建命令
  aim-sdk-ios-dylib.zip               ← 你提供的分发包（已加入 .gitignore，未提交）
```

期望的 `AIMCore.xcframework`：

```
AIMCore.xcframework/
  Info.plist                          → AvailableLibraries: ios-arm64 + ios-arm64-simulator
  ios-arm64/libaim_sdk.a              → platform=iOS, minos 16.0
  ios-arm64/Headers/{libaim_sdk.h, aim_unified.h}
  ios-arm64-simulator/libaim_sdk.a    → platform=iOS-Simulator
```

`scripts/verify-sdk-artifact.py` 会逐切片校验平台/架构/最低系统；不通过就不带 SDK 编译。

### 你提供的产物实测：**不可用于 iOS**

`sdk/aim-sdk-ios-dylib.zip`（build-info: `main@d36266c`，go1.27.5，workflow run `50850383991`）：

| 检查 | 期望 | 实测 |
| --- | --- | --- |
| 文件类型 | 静态库 `.a` / 合法 iOS 库 | `MH_DYLIB`（动态库） |
| `LC_BUILD_VERSION.platform` | 2 = iOS | **1 = macOS** |
| `minos` | ≥16.0 | 11.0（macOS 默认值） |
| 架构 | arm64 device（+ simulator） | 仅 arm64 |
| 导出符号 | `aim_unified_*` | ✅ 齐全 |

根因：cgo 编译时 `CGO_CFLAGS/CGO_LDFLAGS` 只给了 `-isysroot` 和 `-arch`，**没给 `-target`**，
clang 按宿主 macOS 目标链接——产物是"用 iPhoneOS SDK 头文件编出来的 macOS arm64 动态库"。
拿它拼 XCFramework 会被 Xcode 拒绝（`building for iOS, but linking in dylib built for macOS`），
所以我没有拼，也没有提交进仓库。

正确构建（需在 SDK 仓库的 macOS CI 上，`-target` 必须显式给，且用 `c-archive`）已写进 `sdk/VENDORED.md`。

## 7. SDK-GAP-01 修复方案与实际状态

**代码级已修复（在 vendored 副本内），运行时未验证。**

- 改动：`sdk/Sources/AIMSDK/AIMMediaEngine.swift` 增加
  ```swift
  public override init() { super.init() }
  ```
- 为什么够：父类 `NSObject`；全部存储属性（`room`、`coreHandle`、`currentRoomName`、`lkRoom`）都有默认值或为可选；
  `AIMCore.setMediaEngine(_:)` 会注入 `coreHandle` 并注册 `handleCommand` 回调；
  生命周期跟随 `AIMClient`（`logout/close` 时 `deactivateAudioSession()` 并清引用）；不触碰 Go Core、C ABI、事件协议。
- 应用侧：`ChatIOS/SDK/AIMSDKBackend.open()` 现在会 `let engine = AIMMediaEngine(); created.setMediaEngine(engine)`。
- 兼容性：纯 Swift 增量，Android（Kotlin/Java 绑定）零影响；上游合并该补丁后可直接删掉 vendored 副本。
- **未验证**：真实设备上的媒体连接/音视频轨道/音频路由（需要有效 iOS 二进制 + 真机）。

## 8. GitHub Actions 运行链接

**无。** 仓库未推送，Actions 从未触发，因此没有 run 链接可给。

## 9. xcarchive 构建产物

**无。** 需要 macOS Runner 才能产出（工作流会同时上传 `.xcarchive`、日志、`.xcresult`、版本信息）。

## 10. 尚未解决的问题

| 编号 | 问题 | 阻塞点 | 需要的动作 |
| --- | --- | --- | --- |
| 1 | SDK 二进制是 macOS 平台（platform=1）、无 simulator 切片 | SDK 仓库 CI 的 cgo `-target` 缺失 | SDK 侧重新出包（静态库 + 双切片 XCFramework） |
| 2 | 首次编译从未发生 | 无 macOS、未授权 push | 授权 push 后我盯第一轮日志修 |
| 3 | 42 个单测未跑 | 同上 | 同上 |
| 4 | 账户中心真机登录 | Logto 需登记 iOS 回调 `/callback` | 控制台配置 |
| 5 | CallKit / PushKit 后台来电 | Apple 账号 + VoIP 证书 + 真机 | 你提供证书后配置 Secrets |
| 6 | 签名 IPA | 5 个签名 Secrets | 配置后 `signed-ipa` job 才生效 |
| 7 | SDK-GAP-02/03/04/05/06/08/09/10 仍在 | 上游接口缺失 | 按 `docs/sdk-gaps.md` 排期 |

## 11. 待授权的推送内容（尚未执行）

本地已 `git add` 并准备提交，**没有 push**。提交内容：上一轮 43 个源文件 + 本轮新增/修改：

- 新增：`sdk/`（Package.swift、vendored Swift 门面、CAIM、VENDORED.md）、`scripts/verify-sdk-artifact.py`、本报告
- 修改：`.github/workflows/ios-build.yml`（verify-sdk / build / signed-ipa）、`project-sdk.yml`、`scripts/generate-project.sh`、
  `ChatIOS/SDK/AIMSDKBackend.swift`、`ChatIOS/Resources/Info-Debug.plist`、`.gitignore`、`README.md`、`docs/sdk-gaps.md`
- 删除：`scripts/build-aim-staticlib.sh`（按要求不再有构建 SDK 的脚本）

推送命令（等你确认后执行）：

```bash
cd D:\temp\im\chat-ios
git push -u origin main
```

推送后我会立刻用 `workflow_dispatch` 触发一次，取回第一轮真实编译日志并按错误修复。
