# sdk/：AIM iOS SDK 官方发布包（原样副本）

本目录是 `aim-sdk-core` 的 **iOS 发布包原样副本**。App 侧只链接预编译产物，
**构建本工程不需要 Go / cgo / 交叉编译脚本，也不会重新编译 Go Core**。

## 来源

| 项 | 值 |
| --- | --- |
| 上游仓库 | `git@github.com:liaozhimingandy/aim-sdk-core.git` |
| 版本 | `sha-fe2edc`（`sdk/build-info.json` 为准） |
| 上游 commit | `fe2edc4ab2899832414210057393aeb78e6aeeb7`（`main`） |
| CI 运行 | workflow run `50977181025`（`ios` job，构建 + 校验 + dist 包编译自检 + 上游 macOS 单测 全绿） |
| artifact | `aim-sdk-ios-xcframework` → `aim-sdk-ios-sha-fe2edc.zip`，sha256 `141ff5a9cab05dc42e3c257b38585b65ca9789f7cb33b5eedb4f77b530e8b007` |
| 放入日期 | 2026-12-22 |

## 目录内容

```
sdk/
  Package.swift                 SwiftPM 清单：binaryTarget(AIMCore) + CAIM + AIMSDK，iOS 16+，LiveKit 2.9.0
  AIMCore.xcframework/          Go Core 的 C ABI 静态库（-buildmode=c-archive）
    ios-arm64/                  device：arm64 / platform=iOS / minos 16.0
    ios-arm64-simulator/        simulator：arm64 / platform=iOS-Simulator / minos 16.0
  Sources/CAIM/                 C 头（aim_unified.h）+ module.modulemap（不含 link 指令）
  Sources/AIMSDK/               Swift 门面：AIMClient / IM / RTC / Group / Event / Lifecycle
  build-info.json               版本、commit、切片、构建环境
  SHA256SUMS                    其余所有文件的 sha256（除自身与本文件，裁剪后重算）
  verify-artifact.py            官方校验器（能解析 ar / fat / Mach-O / XCFramework）
  README.md                     发布包自带的 SDK 使用说明
  VENDORED.md                   本文件：来源、改动、升级流程
```

工程侧引用方式（`project-sdk.yml`）：

```yaml
packages:
  AIMSDK:
    path: sdk            # 本地包，不触发 Go 编译
```

## 相对官方产物的一处本地改动

**模拟器切片只保留 arm64**（目录 `ios-arm64-simulator`，官方原名 `ios-arm64_x86_64-simulator`）：

- 原因：官方 fat 模拟器切片 `libaim_sdk.a` 为 105,912,040 B（101.0 MiB），
  超过 GitHub 单文件 100 MiB 上限，无法提交进本仓库。
- 做法：从官方 fat 归档中取出 arm64 成员的**原始字节**（等价 `lipo -thin arm64`），未重新编译、
  未改动符号；`Info.plist` 的 `SupportedArchitectures` 同步为 `["arm64"]`，`build-info.json`
  追加 `local_modifications`，`SHA256SUMS` 按裁剪后文件重算。
- 影响：**Apple Silicon Mac 的模拟器完全可用**；Intel Mac 的 x86_64 模拟器不支持
  （真机 arm64 不受影响）。需要 x86_64 模拟器时，用官方完整 zip 里的
  `aim-sdk-ios-sha-fe2edc.zip` 替换整个 `AIMCore.xcframework`，并接受它无法入库（改用 Git LFS 或本地保留）。
- 后续：SDK 仓库自 `87b1e0f` 起默认给静态库加 `-ldflags=-s -w`，官方 fat 切片会显著缩小，
  新的发布包可以直接原样入库、无需再做这处裁剪。

除此之外，`Package.swift`、`Sources/`、`AIMCore.xcframework`（device 切片）与官方 zip 逐字节一致。

> 历史：早前本目录是"手工 vendored + 本地打补丁"的形态（重写 `Package.swift` 去掉
> `unsafeFlags`、改 `module.modulemap`、给 `AIMMediaEngine` 补 `public override init()`）。
> 这些改动已进入上游 SDK（`fe2edc4` 已含公开初始化器），因此现在不再需要任何本地补丁。

## 校验

```bash
python3 scripts/inspect-sdk.py sdk                                        # 状态归类，输出 full/device/none/invalid
python3 sdk/verify-artifact.py sdk/AIMCore.xcframework --min-ios 16.0     # 官方校验器，逐个切片打平台/架构/minos
```

`inspect-sdk.py` 是 CI 与 `generate-project.sh --with-sdk` 的共同入口：`invalid` 时拒绝链接
（链接一个平台不对的二进制，报错会出现在很远的地方，很难查）。

## 升级 SDK

1. 上游 CI 产出新的 `aim-sdk-ios-<version>.zip`（artifact 名 `aim-sdk-ios-xcframework`），下载并核对 `.zip.sha256`；
2. 解压出 `aim-sdk-ios-<version>/`，整体覆盖本目录（保留 `VENDORED.md`）；
3. 若新包的模拟器切片仍是 x86_64+arm64 fat 且超过 100 MiB，按上面「本地改动」重复裁剪，
   并把这次的裁剪记录补到本文件；
4. `python3 scripts/inspect-sdk.py sdk` 必须是 `full`；
5. 提交后看 CI 的 `verify-sdk` job 与 `build` job（Debug / 单测 / Release / 归档）。
6. 更新本文件的来源表（版本、commit、run id、zip sha256）。

不要手改 `sdk/Sources/**` 或 `AIMCore.xcframework`：本地补丁会在下次升级时静默丢失。
需要的改动请提到 `aim-sdk-core` 上游，由上游 CI 产出新包。
