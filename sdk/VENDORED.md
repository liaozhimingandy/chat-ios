# sdk/：AIM iOS SDK 官方发布包（原样副本 + 一处本地补丁，见文末）

本目录是 `aim-sdk-core` 的 **iOS 发布包原样副本**。App 侧只链接预编译产物，
**构建本工程不需要 Go / cgo / 交叉编译脚本，也不会重新编译 Go Core**。

## 来源

| 项 | 值 |
| --- | --- |
| 上游仓库 | `git@github.com:liaozhimingandy/aim-sdk-core.git` |
| 版本 | `sha-8e3159`（以 `sdk/build-info.json` 为准） |
| 上游 commit | `8e3159a445cfc5b597b68fc637a5398d025bc493`（`main`，含 `im.*Invite` 二维码邀请全套 API） |
| CI 运行 | workflow run `51090337351`（`ios` job 全绿：构建 → 切片校验 → dist 包 iOS 模拟器真实编译 → 上游 macOS `swift test`） |
| artifact | `aim-sdk-ios-xcframework`（artifact id `17561321648`）→ `aim-sdk-ios-sha-8e3159.zip`，sha256 `545bb54be0028e09176219f28d1a5c46a492812ae50d3ecf6fb982bccbaa402d` |
| 放入日期 | 2026-12-23 |

**除 `Sources/CAIM/shim.c`（见文末「本地补丁」）外，本目录与官方 zip 解压结果逐字节一致**：
没有重写 `Package.swift`、没有改 `module.modulemap`、没有给 Swift 源码打补丁，也没有裁剪切片。

## 目录内容

```
sdk/
  Package.swift                 SwiftPM 清单：binaryTarget(AIMCore) + CAIM + AIMSDK，iOS 16+，LiveKit 2.9.0
  AIMCore.xcframework/          Go Core 的 C ABI 静态库（-buildmode=c-archive）
    ios-arm64/                  device：arm64 / platform=iOS / minos 16.0（27.7 MB）
    ios-arm64_x86_64-simulator/ simulator：arm64 + x86_64 / platform=iOS-Simulator（53.6 MB，fat）
  Sources/CAIM/                 C 头（aim_unified.h）+ module.modulemap（不含 link 指令）
  Sources/AIMSDK/               Swift 门面：AIMClient / IM / RTC / Group / Event / Lifecycle
  build-info.json               版本、commit、切片、构建环境
  SHA256SUMS                    包内文件 sha256
  verify-artifact.py            官方校验器（能解析 ar / fat / Mach-O / XCFramework）
  README.md                     发布包自带的 SDK 使用说明
  VENDORED.md                   本文件：来源、校验、升级流程
```

工程侧引用方式（`project-sdk.yml`）：

```yaml
packages:
  AIMSDK:
    path: sdk            # 本地包，不触发 Go 编译
```

## 为什么这些改动早前需要、现在不需要

早前本目录是"手工 vendored + 本地打补丁"的形态，做过三件事：重写 `Package.swift` 去掉
`unsafeFlags`、改 `module.modulemap` 去掉 `link "aim_sdk"`、给 `AIMMediaEngine` 补
`public override init()`。这三处改动现在都已在上游（`fe2edc4` 起），并且上游 CI 直接产出
带 `binaryTarget` 的发布包，所以本地补丁全部删除。

二进制体积方面，上游自 `87b1e0f` 起默认给 `go build` 加 `-ldflags=-s -w`：模拟器 fat 切片从
101 MiB 降到 53.6 MiB，**两个切片都能直接提交进本仓库**（GitHub 单文件上限 100 MiB），
不再需要"只保留 arm64 模拟器切片"这种裁剪。

## 校验

```bash
python3 scripts/inspect-sdk.py sdk                                        # 状态归类，输出 full/device/none/invalid
python3 sdk/verify-artifact.py sdk/AIMCore.xcframework --min-ios 16.0     # 官方校验器，逐切片打平台/架构/minos
```

`inspect-sdk.py` 是 CI（`.github/workflows/ios-build.yml` 的 `gate` job（`Inspect SDK package` 步骤））与
`generate-project.sh --with-sdk` 的共同入口：`invalid` 时拒绝链接
（链接一个平台不对的二进制，报错会出现在很远的地方，很难查）。

最近一次在本仓库的校验结果：

```
[ios] ios-arm64_x86_64-simulator -> arm64/x86_64, platform=iOS Simulator, minos 16.0
[ios] ios-arm64                  -> arm64,         platform=iOS,           minos 16.0
RESULT: ok
state=full  version=sha-8e3159
```

## 升级 SDK

1. 上游 CI 产出新的 `aim-sdk-ios-<version>.zip`（artifact 名 `aim-sdk-ios-xcframework`），下载并核对 `.zip.sha256`；
2. 解压出 `aim-sdk-ios-<version>/`，整体覆盖本目录（保留 `VENDORED.md`）；
3. `python3 scripts/inspect-sdk.py sdk` 必须是 `full`，`python3 sdk/verify-artifact.py sdk/AIMCore.xcframework --min-ios 16.0` 必须是 `RESULT: ok`；
4. 提交后确认 CI 的 `verify-sdk` 与 `build` job（Debug / 单测 / Release / 归档）；
5. 更新本文件的来源表（版本、commit、run id、zip sha256）与上面的校验结果。

如果新包的某个切片超过 100 MiB（例如取消剥离符号），推送会被 GitHub 拒绝（失败提示里会写
`File ... is ... MB; this is larger than GitHub's recommended maximum`，硬上限 100 MiB）。
这时先把上游改回 `-ldflags=-s -w`，或改用 Git LFS，**不要**再对官方产物做字节级裁剪。

不要手改 `sdk/Sources/**` 或 `AIMCore.xcframework`：本地补丁会在下次升级时静默丢失。
需要的改动请提到 `aim-sdk-core` 上游，由上游 CI 产出新包。

## 本地补丁（1 处）

### `Sources/CAIM/shim.c`

- **原因**：`CAIM` 是纯头文件目标（只有 `aim_unified.h` + `module.modulemap`）。Xcode 16.4 的
  SwiftPM 集成把每个 package target 编成单个对象文件 `Products/<config>/<Target>.o` 再参与
  App 链接；没有源文件的 target 不会产出 `CAIM.o`，于是链接阶段直接失败：

  ```
  error: Build input file cannot be found:
    .../Build/Products/Debug-iphonesimulator/CAIM.o
  ```

- **内容**：一个只 `#include "aim_unified.h"` 的空编译单元，不定义任何符号、不影响链接语义
  （实现仍然全部来自 `AIMCore.xcframework`）。
- **校验**：已写入 `SHA256SUMS`，`python3 -c` 或 `sha256sum -c` 均通过。
- **后续**：上行到 `aim-sdk-core` 的发布脚本（生成 `Sources/CAIM` 时一并写出该空 TU），
  上游发新包后本补丁可删除。
