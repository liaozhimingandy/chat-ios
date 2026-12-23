#!/usr/bin/env bash
# 本地自检：在没有 macOS / Xcode 的机器上，把「能在本地验证的部分」全部验证掉，
# 避免把明显的问题推上去占用 macOS runner（排队 15 分钟还会被取消）。
#
# 覆盖五件事：
#   1. 所有 workflow 的 `run:` 脚本语法（bash -n）
#   2. CI 里那几个易错步骤的真实控制流（用假的 xcodebuild / xcrun / sudo 跑一遍）
#   3. Swift 核心模型层（Foundation-only 文件）的类型检查
#   4. 全部 Swift 文件的语法解析（-frontend -parse，不依赖 SwiftUI/UIKit，能抓结构性错误）
#   5. 图标资源（Asset Catalog 里的 AppIcon / imageset：尺寸、alpha、引用是否对得上）
#
# 用法：scripts/local-check.sh
# 依赖：bash、python3、pyyaml、swiftc（Linux/macOS 均可；没有 swiftc 时跳过第 3 步）
set -uo pipefail

cd "$(dirname "$0")/.." || exit 1
ROOT=$PWD
FAILED=0
note() { printf '\n=== %s\n' "$*"; }
ok()   { printf '  ✓ %s\n' "$*"; }
bad()  { printf '  ✗ %s\n' "$*"; FAILED=1; }

# ---------------------------------------------------------------- 1. 脚本语法
note "1/5 workflow run 脚本语法检查 (bash -n)"
if ! python3 -c 'import yaml' 2>/dev/null; then
  bad "缺少 python3 pyyaml，无法解析 workflow"
else
  TMP=$(mktemp -d)
  python3 - "$TMP" <<'PY'
import sys, glob, yaml, os
out = sys.argv[1]
n = 0
for wf in glob.glob('.github/workflows/*.yml') + glob.glob('.github/workflows/*.yaml'):
    doc = yaml.safe_load(open(wf, encoding='utf-8')) or {}
    for job, spec in (doc.get('jobs') or {}).items():
        for i, step in enumerate(spec.get('steps') or []):
            run = step.get('run')
            if not run:
                continue
            n += 1
            name = f"{job}-{i}-{step.get('name', 'step')}".replace('/', '_').replace(' ', '_')
            open(os.path.join(out, f'{name}.sh'), 'w', encoding='utf-8').write(run)
print(n)
PY
  COUNT=$(ls "$TMP" | wc -l | tr -d ' ')
  BADFILES=0
  for f in "$TMP"/*.sh; do
    if ! ERR=$(bash -n "$f" 2>&1); then BADFILES=$((BADFILES + 1)); printf '%s\n%s\n' "$f" "$ERR"; fi
  done
  if [ "$BADFILES" -eq 0 ]; then ok "$COUNT 段脚本语法通过"; else bad "$BADFILES 段脚本语法错误"; fi
  rm -rf "$TMP"
fi

# ------------------------------------------------- 2. CI 步骤控制流（假 xcode）
note "2/5 CI 关键步骤控制流（mock xcodebuild / xcrun / sudo）"
MOCK=$(mktemp -d)
mkdir -p "$MOCK/bin" "$MOCK/state" "$MOCK/work"
cat >"$MOCK/bin/sudo" <<'MOCK'
#!/bin/bash
if [ "$1" = "xcode-select" ] && [ "$2" = "-s" ]; then echo "$3" > "$MOCK_STATE/xcode"; exit 0; fi
exit 0
MOCK
cat >"$MOCK/bin/swift" <<'MOCK'
#!/bin/bash
echo "Swift version 6.0.3 (mock)"
MOCK
cat >"$MOCK/bin/xcodebuild" <<'MOCK'
#!/bin/bash
SEL=$(cat "$MOCK_STATE/xcode" 2>/dev/null || echo /Applications/Xcode.app)
case "$1" in
  -version) case "$SEL" in
      *16.2*) echo "Xcode 16.2"; echo "Build version 16C5032a";;
      *) echo "Xcode 26.0"; echo "Build version 26A1";; esac;;
  -showsdks) printf '\tiOS 18.5 -sdk iphoneos18.5\n\tSimulator - iOS 18.5 -sdk iphonesimulator18.5\n';;
  -project)
    if [ "${MOCK_NO_DEST:-0}" = "1" ]; then
      printf '\tIneligible destinations for the "ChatIOS" scheme:\n\t\t{ platform:iOS, id:dvtdevice-DVTiPhonePlaceholder-iphoneos:placeholder, name:Any iOS Device, error:iOS 18.2 is not installed }\n'
    else
      printf '\tAvailable destinations for the "ChatIOS" scheme:\n'
      printf '\t\t{ platform:iOS Simulator, id:dvtdevice-DVTiOSDeviceSimulatorPlaceholder-iphonesimulator:placeholder, name:Any iOS Simulator Device }\n'
      printf '\t\t{ platform:iOS Simulator, arch:arm64, id:4C16E39F-BE6E-4A98-AD9A-84977CCC5180, OS:18.5, name:iPad (10th generation) }\n'
    fi;;
esac
exit 0
MOCK
cat >"$MOCK/bin/xcrun" <<'MOCK'
#!/bin/bash
SEL=$(cat "$MOCK_STATE/xcode" 2>/dev/null || echo /Applications/Xcode.app)
case "$1 $2 ${3:-}" in
  "simctl list runtimes")
    echo "== Runtimes =="
    if [ "${MOCK_NO_RUNTIME:-0}" = "1" ] || [[ "$SEL" == *16.2* ]]; then echo "-- Unavailable --"
    else echo "iOS 18.5 (18.5 - 22F76) - com.apple.CoreSimulator.SimRuntime.iOS-18-5"
         echo "iOS 18.2 (18.2 - 22C150) (unavailable, runtime profile not found) - com.apple.CoreSimulator.SimRuntime.iOS-18-2"; fi;;
  "simctl list devices"|"simctl list devices available")
    echo "== Devices =="; echo "-- iOS 18.5 --"
    [ "${MOCK_NO_DEVICE:-0}" = "1" ] || echo "    iPhone 16 (1A2B3C4D-1111-2222-3333-444455556666) (Shutdown)";;
  "simctl list devicetypes")
    echo "iPhone 16 (com.apple.CoreSimulator.SimDeviceType.iPhone-16)";;
  "simctl create "*)
    echo "$5 $6" >> "$MOCK_STATE/create.log"; echo "NEW-UDID";;
esac
exit 0
MOCK
# curl / unzip 的替身：验证 Install XcodeGen 走「release zip 直下」这条路能装好并跑起来。
cat >"$MOCK/bin/curl" <<'MOCK'
#!/bin/bash
out=""
while [ $# -gt 0 ]; do
  case "$1" in -o) out="$2"; shift 2;; --retry|--retry-delay) shift 2;; -fsSL|-fsS|-sSL|-s) shift;; *) last="$1"; shift;; esac
done
[ -n "$out" ] && echo "fake-zip" > "$out"
echo "curl $last" >&2
exit 0
MOCK
cat >"$MOCK/bin/unzip" <<'MOCK'
#!/bin/bash
dest=""
while [ $# -gt 0 ]; do
  case "$1" in -d) dest="$2"; shift 2;; -q|-o|-qo) shift;; *) shift;; esac
done
mkdir -p "$dest/xcodegen/bin"
printf '#!/bin/bash\necho "Version: 2.49.1"\n' > "$dest/xcodegen/bin/xcodegen"
chmod +x "$dest/xcodegen/bin/xcodegen"
exit 0
MOCK
cat >"$MOCK/bin/brew" <<'MOCK'
#!/bin/bash
echo "brew $*" >&2
exit 0
MOCK
chmod +x "$MOCK"/bin/*
# /Applications 只在 macOS 存在；Linux 上用临时目录代替，并改写脚本里的路径
APPS=/Applications
if [ ! -d /Applications ]; then
  APPS="$MOCK/Applications"
  mkdir -p "$APPS/Xcode_16.2.app" "$APPS/Xcode.app"
fi
export MOCK_STATE="$MOCK/state"
export PATH="$MOCK/bin:$PATH"

python3 - "$MOCK" "$APPS" <<'PY'
import sys, yaml
out, apps = sys.argv[1], sys.argv[2]
doc = yaml.safe_load(open('.github/workflows/ios-build.yml', encoding='utf-8')) or {}
steps = {s.get('name'): s['run'] for s in doc['jobs']['build']['steps'] if s.get('run')}
for name in ('Select Xcode', 'Ensure a simulator device', 'Pick destinations', 'Install XcodeGen'):
    body = steps[name].replace('/Applications', apps)
    open(f"{out}/{name.replace(' ', '_')}.sh", 'w', encoding='utf-8').write(body)
PY

run_step() { # run_step <name> [ENV=VAL ...]
  local name=$1; shift
  rm -rf "$MOCK/work"; mkdir -p "$MOCK/work"; cd "$MOCK/work" || return 1
  touch ChatIOS.xcodeproj
  : >"$MOCK/state/xcode"; : >"$MOCK/state/create.log"
  # 清掉上一步可能残留的 MOCK_* 开关：run_step 是函数，export 会留在当前 shell 里
  unset MOCK_NO_DEVICE MOCK_NO_DEST MOCK_NO_RUNTIME
  export GITHUB_OUTPUT="$MOCK/work/out.txt"; : >"$GITHUB_OUTPUT"
  export GITHUB_PATH="$MOCK/work/path.txt"; : >"$GITHUB_PATH"
  export PROJECT_NAME=ChatIOS SCHEME=ChatIOS APP_NAME=AIM XCODEGEN_VERSION=2.49.1
  local kv
  for kv in "$@"; do export "$kv"; done
  bash -e "$MOCK/$name.sh" 2>&1
  local rc=$?
  cd "$ROOT" || return 1
  return $rc
}

check() { # check <desc> <match|nomatch> <pattern>
  local desc=$1 mode=$2 pat=$3
  if grep -qE "$pat" "$OUT"; then
    [ "$mode" = "match" ] && ok "$desc" || bad "$desc（不应出现：$pat）"
  else
    [ "$mode" = "nomatch" ] && ok "$desc" || bad "$desc（未出现：$pat）"
  fi
}

OUT="$MOCK/out.log"
run_step Select_Xcode XCODE_VERSION=16.2 >"$OUT" 2>&1; RC=$?
check "16.2 缺可用运行时时被跳过" match "✗ .*16.2.*跳过"
grep -q "^path=" "$MOCK/work/out.txt" && ok "写出 path 输出" || bad "缺少 path 输出"

run_step Ensure_a_simulator_device MOCK_NO_DEVICE=1 >"$OUT" 2>&1; RC=$?
[ -s "$MOCK/state/create.log" ] && ok "无设备时自动 simctl create" || bad "未创建模拟器"

run_step Pick_destinations >"$OUT" 2>&1; RC=$?
grep -q "^simulator=platform=iOS Simulator,id=1A2B3C4D" "$MOCK/work/out.txt" \
  && ok "simctl 优先：直接取到模拟器 UDID（不把 placeholder 当 UDID）" || bad "UDID 取值错误"

run_step Pick_destinations MOCK_NO_DEVICE=1 >"$OUT" 2>&1; RC=$?
grep -q "^simulator=platform=iOS Simulator,id=4C16E39F" "$MOCK/work/out.txt" \
  && ok "simctl 无设备时退回 -showdestinations 也能取到 UDID" || bad "退回逻辑没选出 UDID"

run_step Pick_destinations MOCK_NO_DEVICE=1 MOCK_NO_DEST=1 >"$OUT" 2>&1; RC=$?
[ "$RC" -ne 0 ] && grep -q "没有任何可用的 iOS 模拟器 destination" "$OUT" \
  && ok "全部无 destination 时明确失败并打印诊断" || bad "无 destination 场景未按预期失败"

# XcodeGen 必须走 release zip 直下（brew 6~7 分钟是历史最大耗时点），这里用 mock 的
# curl/unzip 验证控制流、缓存命中与 PATH 写出。
ORIG_HOME="$HOME"
HOME="$MOCK/home"; mkdir -p "$HOME"
export HOME
run_step Install_XcodeGen >"$OUT" 2>&1; RC=$?
[ "$RC" -eq 0 ] && grep -q "Version: 2.49.1" "$OUT" \
  && ok "XcodeGen 走 release zip 安装并可直接运行" || bad "XcodeGen 安装控制流失败"
grep -q "brew install" "$OUT" && bad "不该回退 brew" || ok "没有回退 brew"
grep -q "xcodegen/bin" "$MOCK/work/path.txt" && ok "已写入 GITHUB_PATH" || bad "缺少 GITHUB_PATH 写入"
run_step Install_XcodeGen >"$OUT" 2>&1
grep -q "命中缓存" "$OUT" && ok "第二次安装命中本地缓存" || bad "缓存未命中"
HOME="$ORIG_HOME"; export HOME

# ------------------------------------------------------------ 3. Swift 类型检查
note "3/5 Swift 核心层类型检查"
SWIFTC=$(command -v swiftc || true)
[ -z "$SWIFTC" ] && [ -x /opt/swift/usr/bin/swiftc ] && SWIFTC=/opt/swift/usr/bin/swiftc
if [ -z "$SWIFTC" ]; then
  echo "  - 未找到 swiftc，跳过（macOS/装有 Swift 的机器会执行）"
else
  # 只挑 Foundation-only 的文件：SwiftUI/UIKit/Combine 在非 macOS 上不存在，
  # 这部分只能靠 CI；这里守住的是模型层与 SDK 协议层（历史 bug 都出在这里）。
  FILES=(
    ChatIOS/Core/AimError.swift ChatIOS/Core/AppConfig.swift ChatIOS/Core/ConversationIDs.swift
    ChatIOS/Core/Formatters.swift ChatIOS/Core/JWT.swift ChatIOS/Core/MessageContent.swift
    ChatIOS/Core/MessageModel.swift
    ChatIOS/SDK/SDKModels.swift ChatIOS/SDK/AIMBackend.swift ChatIOS/SDK/AIMUnavailableBackend.swift
    ChatIOS/Features/QR/InviteModels.swift ChatIOS/Features/QR/InviteQrParser.swift ChatIOS/Features/QR/InviteStore.swift
  )
  if OUT=$("$SWIFTC" -typecheck -swift-version 5 "${FILES[@]}" 2>&1); then
    ok "核心模型/SDK 协议层类型检查通过"
  else
    printf '%s\n' "$OUT" | grep -E "error:" | head -30
    bad "核心层类型检查失败"
  fi
fi

# ------------------------------------------------------- 4. Swift 语法解析
note "4/5 Swift 语法解析（全部源文件）"
if [ -z "$SWIFTC" ]; then
  echo "  - 未找到 swiftc，跳过"
else
  PARSEFAIL=0
  PARSEN=0
  while IFS= read -r f; do
    PARSEN=$((PARSEN + 1))
    if ! OUTF=$("$SWIFTC" -frontend -parse "$f" 2>&1); then
      PARSEFAIL=$((PARSEFAIL + 1))
      printf '%s\n%s\n' "$f" "$(printf '%s\n' "$OUTF" | grep -E 'error:' | head -5)"
    fi
  done < <(find ChatIOS -name '*.swift' -type f | sort)
  if [ "$PARSEFAIL" -eq 0 ]; then ok "$PARSEN 个 Swift 文件语法解析通过"; else bad "$PARSEFAIL 个文件语法错误"; fi
fi

# ------------------------------------------------------------ 5. 图标资源
note "5/5 图标资源检查 (scripts/check-icons.py)"
if ICONOUT=$(python3 scripts/check-icons.py 2>&1); then
  printf '%s\n' "$ICONOUT" | sed 's/^/  /'
  ok "App 图标尺寸/alpha/引用一致"
else
  printf '%s\n' "$ICONOUT" | sed 's/^/  /'
  bad "图标资源有问题（见上）"
fi

rm -rf "$MOCK"
echo
if [ "$FAILED" -eq 0 ]; then echo "全部本地检查通过，可以推送触发 CI"; else echo "存在失败项，先修再推"; fi
exit "$FAILED"
