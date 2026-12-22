# Vendored: AIM iOS SDK 封装（sdk/）

本目录是 **`aim-sdk-core` 的 iOS 平台封装在本仓库内的副本**，目的是：
把上游 `unsafeFlags` + 绝对路径的链接方式换成 `binaryTarget`，让工程可以在任意机器/CI 上解析依赖，
并对 `AIMMediaEngine` 做一处最小修复（上游未提供公开初始化器）。

## 来源

| 项 | 值 |
| --- | --- |
| 上游仓库 | `git@github.com:liaozhimingandy/aim-sdk-core.git` |
| 上游路径 | `platforms/ios/` |
| 基线 commit | `d36266c8f09cdf7d14b71c82ee721a42fa745fa1`（`main`，见 sdk 产物的 `build-info.json`） |
| 复制日期 | 2026-12-22 |
| 复制范围 | `Sources/AIMSDK/*.swift`、`Sources/CAIM/{module.modulemap,include/aim_unified.h}` |

## 相对上游的改动

1. **`Package.swift` 重写**：`binaryTarget(name: "AIMCore", path: "AIMCore.xcframework")` 取代
   `.unsafeFlags(["-L", <绝对路径>/build/ios, "-laim_sdk", ...])`；平台提升到 `.iOS(.v16)`。
2. **`Sources/CAIM/module.modulemap` 去掉 `link "aim_sdk"`**：链接由 `binaryTarget` 负责，
   避免 autolink 在找不到 `-laim_sdk` 搜索路径时失败。
3. **`Sources/AIMSDK/AIMMediaEngine.swift` 增加 `public override init()`**（PATCH-01）。
   上游该类没有公开初始化器，`AIMClient.setMediaEngine(_:)` 也没有内部创建路径，
   于是调用方永远无法把 LiveKit 引擎挂到 Core 上 —— 这是 SDK-GAP-01 的根因。

除上述三点外，Swift 源码与上游逐字一致。

## 上游建议同步的补丁

```swift
// platforms/ios/Sources/AIMSDK/AIMMediaEngine.swift
public final class AIMMediaEngine: NSObject, @unchecked Sendable {
    ...
    public override init() { super.init() }
}
```

兼容性：纯 Swift 增量，不触碰 Go Core、C ABI、事件协议与 Android 实现；
已有调用方（目前没有）不受影响。上游合并后可直接删除本仓库的 vendored 副本，
改用 `.package(url: "<sdk-repo>", ...)` + `binaryTarget` 的正式包。

## 二进制：`AIMCore.xcframework`

**当前仓库内没有这个文件**，因为拿到的产物不可用（详见 `docs/sdk-gaps.md` 的 SDK-GAP-12）：

| 检查项 | 期望 | 实际（`sdk/aim-sdk-ios-dylib.zip`，`libaim_sdk.dylib`） |
| --- | --- | --- |
| 文件类型 | iOS 库 | MH_DYLIB（动态库） |
| `LC_BUILD_VERSION.platform` | 2（iOS） | **1（macOS）** |
| 架构 | arm64（device）+ arm64/x86_64（simulator） | 仅 arm64（device） |
| 最低系统 | ≥ 16.0 | 11.0（macOS 默认） |
| 导出符号 | `aim_unified_*` | ✅ 存在 |

platform=1 说明这次是 `CGO_CFLAGS` 只给了 `-isysroot`/`-arch` 而没给 `-target`，
clang 按宿主 macOS 目标链接，产物是"用 iOS SDK 头文件编译出来的 macOS arm64 动态库"，
iOS App 无法链接/加载。**不能用它拼 XCFramework**（等于把无效产物伪装成有效产物）。

### 产出可用 XCFramework 的正确做法（在 SDK 仓库的 CI 上执行）

```bash
SDK=$(xcrun --sdk iphoneos --show-sdk-path)
SIM=$(xcrun --sdk iphonesimulator --show-sdk-path)
CGO_ENABLED=1 GOOS=ios GOARCH=arm64 \
  CGO_CFLAGS="-target arm64-apple-ios16.0 -isysroot $SDK -arch arm64" \
  CGO_LDFLAGS="-target arm64-apple-ios16.0 -isysroot $SDK -arch arm64" \
  go build -buildmode=c-archive -o build/ios/libaim_sdk.a ./capi

CGO_ENABLED=1 GOOS=ios GOARCH=arm64 \
  CGO_CFLAGS="-target arm64-apple-ios16.0-simulator -isysroot $SIM -arch arm64" \
  CGO_LDFLAGS="-target arm64-apple-ios16.0-simulator -isysroot $SIM -arch arm64" \
  go build -buildmode=c-archive -o build/ios-sim/libaim_sdk.a ./capi

xcodebuild -create-xcframework \
  -library build/ios/libaim_sdk.a     -headers build/ios/libaim_sdk.h \
  -library build/ios-sim/libaim_sdk.a -headers build/ios-sim/libaim_sdk.h \
  -output AIMCore.xcframework
```

要点：`-target` 必须显式给出（这是本次产物变成 macOS 库的直接原因）；用
`c-archive`（静态库）而不是 `c-shared`，避免 App 里嵌动态库、也避免 App Store 拒绝。

生成后放到 `sdk/AIMCore.xcframework`，然后运行：

```bash
python3 scripts/verify-sdk-artifact.py sdk/AIMCore.xcframework
```

脚本会校验切片平台/架构/最低系统版本，只有通过校验才会被 CI 用于链接。

## 更新流程（上游有新 commit 时）

1. 在 SDK 仓库 checkout 新 commit，记录 hash；
2. 覆盖 `sdk/Sources/AIMSDK/*.swift` 与 `sdk/Sources/CAIM/**`；
3. 重新打 PATCH-01（若上游已合并则跳过），更新本文件里的基线 commit；
4. 用新版 `AIMCore.xcframework` 跑 `scripts/verify-sdk-artifact.py` 与 CI。
