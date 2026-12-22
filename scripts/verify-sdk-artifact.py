#!/usr/bin/env python3
"""校验 AIM iOS 二进制产物是否可被 iOS 工程链接。

用法：
    python3 scripts/verify-sdk-artifact.py sdk/AIMCore.xcframework
    python3 scripts/verify-sdk-artifact.py --dylib path/to/libaim_sdk.dylib

退出码：0 可用；2 文件缺失；3 平台/架构不合法。

只做静态校验（Mach-O 头 + xcframework 结构），不需要 macOS：
  - 平台必须是 iOS(2) 或 iOS Simulator(7)，出现 macOS(1) 直接判为不可用；
  - device 切片必须是 arm64；
  - 最低系统版本必须 >= 16.0；
  - 模拟器切片（可选）决定能否带 SDK 跑 xcodebuild test。
"""
from __future__ import annotations

import json
import os
import plistlib
import struct
import sys

PLATFORM_NAMES = {1: "macOS", 2: "iOS", 3: "tvOS", 4: "watchOS", 6: "macCatalyst", 7: "iOS-simulator"}
CPU_ARM64 = 0x0100000C
CPU_X86_64 = 0x01000007

LC_BUILD_VERSION = 0x32
LC_VERSION_MIN_IPHONEOS = 0x25
MH_MAGIC_64 = b"\xcf\xfa\xed\xfe"
FAT_MAGIC = b"\xca\xfe\xba\xbe"
FAT_CIGAM = b"\xbe\xba\xfe\xca"


def parse_macho_header(path: str) -> dict:
    """解析单个 thin Mach-O 的 CPU 与 platform/minos。"""
    with open(path, "rb") as fh:
        data = fh.read()
    if data[:4] != MH_MAGIC_64:
        return {"error": f"不是 64 位 Mach-O（magic={data[:4].hex()}）"}
    cputype, _sub, filetype, ncmds, _size, _flags, _rsv = struct.unpack_from("<iiIIIII", data, 4)
    platform, minos = None, None
    off = 32
    for _ in range(ncmds):
        if off + 8 > len(data):
            break
        cmd, cmdsize = struct.unpack_from("<II", data, off)
        if cmd == LC_BUILD_VERSION:
            p, minos_raw, _sdk = struct.unpack_from("<III", data, off + 8)
            platform = p
            minos = f"{minos_raw >> 16}.{(minos_raw >> 8) & 0xFF}"
        elif cmd == LC_VERSION_MIN_IPHONEOS:
            ver = struct.unpack_from("<I", data, off + 8)[0]
            platform = 2
            minos = f"{ver >> 16}.{(ver >> 8) & 0xFF}"
        off += cmdsize
    return {
        "cputype": cputype,
        "filetype": filetype,
        "platform": platform,
        "platform_name": PLATFORM_NAMES.get(platform, f"unknown({platform})"),
        "minos": minos,
        "slices": 1,
    }


def parse_binary(path: str) -> list:
    """返回该文件的切片信息列表（支持 FAT）。"""
    with open(path, "rb") as fh:
        magic = fh.read(4)
    if magic in (FAT_MAGIC, FAT_CIGAM):
        with open(path, "rb") as fh:
            data = fh.read()
        nfat = struct.unpack_from(">I", data, 4)[0]
        out = []
        for i in range(nfat):
            _cputype, _sub, offset, size, _align = struct.unpack_from(">iiIII", data, 8 + i * 20)
            out.append(parse_macho_header_slice(data[offset:offset + size]))
        return out
    return [parse_macho_header(path)]


def parse_macho_header_slice(data: bytes) -> dict:
    if data[:4] != MH_MAGIC_64:
        return {"error": "slice 不是 64 位 Mach-O"}
    cputype, _s, filetype, ncmds, _sz, _f, _r = struct.unpack_from("<iiIIIII", data, 4)
    platform, minos = None, None
    off = 32
    for _ in range(ncmds):
        cmd, cmdsize = struct.unpack_from("<II", data, off)
        if cmd == LC_BUILD_VERSION:
            p, minos_raw, _sdk = struct.unpack_from("<III", data, off + 8)
            platform, minos = p, f"{minos_raw >> 16}.{(minos_raw >> 8) & 0xFF}"
        elif cmd == LC_VERSION_MIN_IPHONEOS:
            ver = struct.unpack_from("<I", data, off + 8)[0]
            platform, minos = 2, f"{ver >> 16}.{(ver >> 8) & 0xFF}"
        off += cmdsize
    return {"cputype": cputype, "filetype": filetype, "platform": platform,
            "platform_name": PLATFORM_NAMES.get(platform, f"unknown({platform})"), "minos": minos}


def arch_name(cputype: int) -> str:
    return {CPU_ARM64: "arm64", CPU_X86_64: "x86_64"}.get(cputype, hex(cputype))


def check_arch(cputype: int, platform) -> bool:
    if platform == 7:  # 模拟器：arm64 或 x86_64 都可以
        return cputype in (CPU_ARM64, CPU_X86_64)
    return cputype == CPU_ARM64


def min_version_ok(minos) -> bool:
    if not minos:
        return True
    try:
        major = int(str(minos).split(".")[0])
    except ValueError:
        return True
    return major >= 16


def verify_xcframework(root: str) -> dict:
    info_path = os.path.join(root, "Info.plist")
    if not os.path.isdir(root):
        return {"state": "none", "ok": False, "reason": f"不存在：{root}"}
    if not os.path.isfile(info_path):
        return {"state": "invalid", "ok": False, "reason": "缺少 Info.plist"}
    with open(info_path, "rb") as fh:
        info = plistlib.load(fh)
    libraries = info.get("AvailableLibraries") or []
    if not libraries:
        return {"state": "invalid", "ok": False, "reason": "AvailableLibraries 为空"}

    device, simulator, problems = [], [], []
    for lib in libraries:
        identifier = lib.get("LibraryIdentifier", "")
        relative = lib.get("LibraryPath", "")
        binary = os.path.join(root, identifier, relative)
        if not os.path.isfile(binary):
            problems.append(f"{identifier}: 找不到 {relative}")
            continue
        for slice_info in parse_binary(binary):
            if "error" in slice_info:
                problems.append(f"{identifier}: {slice_info['error']}")
                continue
            entry = {
                "identifier": identifier,
                "binary": relative,
                "arch": arch_name(slice_info["cputype"]),
                "platform": slice_info["platform_name"],
                "minos": slice_info.get("minos"),
                "filetype": slice_info["filetype"],
            }
            if slice_info["platform"] not in (2, 7):
                problems.append(f"{identifier}: 平台 {slice_info['platform_name']} 不是 iOS")
            elif not check_arch(slice_info["cputype"], slice_info["platform"]):
                problems.append(f"{identifier}: 架构 {entry['arch']} 与平台 {entry['platform']} 不匹配")
            elif not min_version_ok(slice_info.get("minos")):
                problems.append(f"{identifier}: 最低系统 {slice_info.get('minos')} < 16.0")
            else:
                (simulator if slice_info["platform"] == 7 else device).append(entry)

    ok = not problems and bool(device)
    state = "none"
    if ok:
        state = "full" if simulator else "device"
    return {
        "state": state,
        "ok": ok,
        "device": device,
        "simulator": simulator,
        "problems": problems,
    }


def main(argv: list) -> int:
    if len(argv) < 2:
        print(__doc__)
        return 1
    if argv[1] == "--dylib":
        target = argv[2]
        if not os.path.isfile(target):
            print(json.dumps({"ok": False, "reason": f"不存在：{target}"}, ensure_ascii=False))
            return 2
        slices = parse_binary(target)
        ok = True
        for s in slices:
            if s.get("platform") not in (2, 7):
                ok = False
        print(json.dumps({"ok": ok, "slices": slices}, ensure_ascii=False, indent=2))
        return 0 if ok else 3

    target = argv[1]
    result = verify_xcframework(target)
    print(json.dumps(result, ensure_ascii=False, indent=2))
    if result["state"] == "none" and not os.path.isdir(target):
        return 2
    return 0 if result["ok"] else 3


if __name__ == "__main__":
    sys.exit(main(sys.argv))
