#!/usr/bin/env python3
"""判定 sdk/ 里的 AIM SDK 发布包能用到什么程度，输出 JSON。

用法：
    python3 scripts/inspect-sdk.py            # 默认检查 ./sdk
    python3 scripts/inspect-sdk.py sdk

输出（stdout，单行 JSON）：
    {"state": "full"|"device"|"none"|"invalid", "ok": bool, "version": "...", "commit": "...",
     "simulator": bool, "problems": [...]}

state 含义（与 .github/workflows/ios-build.yml、scripts/generate-project.sh 对齐）：
    full     device + simulator 切片齐全 → 带 SDK 编真机、带 SDK 跑模拟器测试
    device   只有 device 切片          → 带 SDK 编真机，单元测试退回不链接 SDK
    none     没有 sdk/AIMCore.xcframework（或根本没有 sdk/）
    invalid  有文件但校验不通过（平台/架构/最低版本不对，或包结构损坏）

校验本身不在这里实现：发布包自带 `sdk/verify-artifact.py`（官方校验器，能解析
ar 静态库 / fat / Mach-O / XCFramework），本脚本只负责调用它并归类状态，
避免 App 仓库再维护一份二进制解析逻辑。

退出码：0 = 可链接（full/device/none）；3 = invalid（拒绝用这份二进制链接 App）。
"""

import json
import os
import plistlib
import subprocess
import sys

DEFAULT_SDK_DIR = "sdk"
MIN_IOS = "16.0"


def load_build_info(sdk_dir):
    path = os.path.join(sdk_dir, "build-info.json")
    if not os.path.isfile(path):
        return {}
    try:
        with open(path, encoding="utf-8") as handle:
            return json.load(handle)
    except (OSError, ValueError):
        return {}


def has_simulator_slice(xcframework):
    info_path = os.path.join(xcframework, "Info.plist")
    try:
        with open(info_path, "rb") as handle:
            info = plistlib.load(handle)
    except (OSError, plistlib.InvalidFileException, ValueError):
        return False
    for lib in info.get("AvailableLibraries", []):
        platform = lib.get("SupportedPlatform")
        variant = lib.get("SupportedPlatformVariant")
        if platform == "ios" and variant == "simulator":
            return True
    return False


def run_verifier(sdk_dir, xcframework):
    """调用发布包自带的官方校验器。返回 (ok, 输出文本)。"""
    verifier = os.path.join(sdk_dir, "verify-artifact.py")
    if not os.path.isfile(verifier):
        return False, f"缺少 {verifier}（发布包里必须带官方校验器）"
    try:
        proc = subprocess.run(
            [sys.executable, verifier, xcframework, "--min-ios", MIN_IOS],
            capture_output=True,
            text=True,
            timeout=300,
        )
    except (OSError, subprocess.SubprocessError) as exc:  # pragma: no cover - 环境异常
        return False, f"校验器执行失败：{exc}"
    output = (proc.stdout or "") + (proc.stderr or "")
    return proc.returncode == 0, output.strip()


def inspect(sdk_dir=DEFAULT_SDK_DIR):
    xcframework = os.path.join(sdk_dir, "AIMCore.xcframework")
    info = load_build_info(sdk_dir)
    report = {
        "state": "none",
        "ok": True,
        "version": info.get("version", ""),
        "commit": info.get("git_commit_short", ""),
        "minos": info.get("minos", ""),
        "simulator": False,
        "problems": [],
    }

    if not os.path.isdir(xcframework):
        report["problems"].append(f"未找到 {xcframework}：本次不链接 AIM SDK")
        return report, 0

    ok, output = run_verifier(sdk_dir, xcframework)
    if not ok:
        report["state"] = "invalid"
        report["ok"] = False
        report["problems"].append(output or "校验器未通过（无输出）")
        return report, 3

    report["simulator"] = has_simulator_slice(xcframework)
    report["state"] = "full" if report["simulator"] else "device"
    return report, 0


def main(argv):
    sdk_dir = argv[1] if len(argv) > 1 else DEFAULT_SDK_DIR
    report, code = inspect(sdk_dir)
    print(json.dumps(report, ensure_ascii=False))
    return code


if __name__ == "__main__":
    sys.exit(main(sys.argv))
