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
  REPORT_FILE="$(mktemp)"
  trap 'rm -f "$REPORT_FILE"' EXIT
  if ! python3 scripts/inspect-sdk.py sdk > "$REPORT_FILE"; then
    cat "$REPORT_FILE" >&2
    cat >&2 <<'EOF'

sdk/AIMCore.xcframework 存在但校验不通过（平台/架构/最低系统不对，或包结构损坏）。
拒绝生成链接 SDK 的工程 —— 链接一个无效二进制比构建失败更难排查。
先跑 `python3 scripts/inspect-sdk.py sdk` 看具体问题，再按 sdk/VENDORED.md 的“升级 SDK”步骤换包。
EOF
    exit 2
  fi
  cat "$REPORT_FILE"
  STATE="$(python3 -c 'import json,sys; print(json.load(open(sys.argv[1]))["state"])' "$REPORT_FILE")"
  if [[ "$STATE" == "none" ]]; then
    cat >&2 <<'EOF'
sdk/AIMCore.xcframework 不存在，拒绝生成链接 SDK 的工程。
请把 aim-sdk-core 的 iOS 发布包解压到 sdk/（见 sdk/VENDORED.md）。
EOF
    exit 2
  fi
  echo "使用 SDK 工程（state=${STATE}）"
  xcodegen generate --spec project-sdk.yml
else
  echo "使用基础工程（不链接 AIM SDK）"
  xcodegen generate --spec project.yml
fi

echo "已生成 ${ROOT}/ChatIOS.xcodeproj"
