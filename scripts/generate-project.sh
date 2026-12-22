#!/usr/bin/env bash
# 生成 Xcode 工程。
#
#   ./scripts/generate-project.sh              # 不链接 SDK（App 走 AIMUnavailableBackend，能编译能跑 UI/单测）
#   ./scripts/generate-project.sh --with-sdk   # 链接 sdk/ 里的 AIMSDK（需 sdk/AIMCore.xcframework 校验通过）
#
# 前置：brew install xcodegen
set -euo pipefail

ROOT="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
cd "$ROOT"

WITH_SDK=0
[[ "${1:-}" == "--with-sdk" ]] && WITH_SDK=1

if ! command -v xcodegen >/dev/null 2>&1; then
  echo "缺少 xcodegen：brew install xcodegen" >&2
  exit 1
fi

if [[ "$WITH_SDK" == "1" ]]; then
  if ! python3 scripts/verify-sdk-artifact.py sdk/AIMCore.xcframework; then
    cat >&2 <<'EOF'
sdk/AIMCore.xcframework 缺失或校验失败，拒绝生成链接 SDK 的工程。
请先放入由 macOS 产出的有效 XCFramework（至少含 iOS device 切片；要跑模拟器测试还需 simulator 切片）。
构建方法见 sdk/VENDORED.md。
EOF
    exit 2
  fi
  echo "使用 SDK 工程（sdk/AIMCore.xcframework）"
  xcodegen generate --spec project-sdk.yml
else
  echo "使用基础工程（不链接 AIM SDK）"
  xcodegen generate --spec project.yml
fi

echo "已生成 ${ROOT}/ChatIOS.xcodeproj"
