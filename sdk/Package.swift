// swift-tools-version:5.7
import PackageDescription

// AIM iOS SDK 包（本仓库内的可移植封装）。
//
// 与上游 `aim-core-sdk/platforms/ios` 的差别只有两点，见 VENDORED.md：
//   1. 用 `binaryTarget` 引用 `AIMCore.xcframework`，不再用
//      `unsafeFlags(["-L", <绝对路径>, "-laim_sdk"])`，因此可以作为本地/远程包被引用；
//   2. `AIMMediaEngine` 增加了 `public override init()`（PATCH-01）。
//
// 前置条件：`AIMCore.xcframework` 必须是由 macOS 产出、含 iOS 切片（device，且希望跑模拟器测试时
// 还要有 arm64-simulator 切片）的有效二进制。缺失或切片不合法时 SwiftPM 解析会直接失败——
// 这是刻意的：绝不让无效二进制伪装成可用产物。
let package = Package(
    name: "AIMSDK",
    platforms: [.iOS(.v16)],
    products: [
        .library(name: "AIMSDK", targets: ["AIMSDK"]),
    ],
    dependencies: [
        // 与上游一致：固定 LiveKit Swift 2.9.0（引擎按该版本公开 API 编写）。
        .package(url: "https://github.com/livekit/client-sdk-swift", exact: "2.9.0"),
    ],
    targets: [
        // C ABI 声明（aim_unified.h）。只提供声明，库本身由 binaryTarget 链接。
        .target(name: "CAIM", path: "Sources/CAIM"),
        // Go Core 二进制。由 SDK 仓库 CI 产出后被复制到这里。
        .binaryTarget(name: "AIMCore", path: "AIMCore.xcframework"),
        .target(
            name: "AIMSDK",
            dependencies: [
                "CAIM",
                "AIMCore",
                .product(name: "LiveKit", package: "client-sdk-swift"),
            ],
            path: "Sources/AIMSDK"
        ),
    ]
)
