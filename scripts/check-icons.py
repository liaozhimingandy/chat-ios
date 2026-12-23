#!/usr/bin/env python3
"""校验 iOS 图标资源（Asset Catalog 里的 *.appiconset）。

在没有 Xcode 的机器上（Windows / Linux）把「图标这一层」能提前查出来的问题全部查出来，
不用等 GitHub Actions 的 macOS runner：

  1. Contents.json 能被解析，结构合法
  2. 列出的每个 filename 真实存在（反向也查：多余文件会漏进 App 包）
  3. PNG 实际像素尺寸 == size * scale
  4. App Store 用的 1024x1024 不能带 alpha 通道（带 alpha 上传会被拒）
  5. 每个 imageset / appiconset 目录都有 Contents.json

用法：
    python3 scripts/check-icons.py                      # 默认查 ChatIOS/Resources/Assets.xcassets
    python3 scripts/check-icons.py 某个/Assets.xcassets
退出码 0 = 通过，1 = 发现问题（每条都会打印 file:line 级别的原因）。
"""

from __future__ import annotations

import json
import struct
import sys
from pathlib import Path

DEFAULT_CATALOG = Path("ChatIOS/Resources/Assets.xcassets")

# PNG color type -> 是否自带 alpha 通道
ALPHA_COLOR_TYPES = {4, 6}


def read_png_header(path: Path):
    """返回 (width, height, bit_depth, color_type)；非 PNG 返回 None。"""

    with path.open("rb") as fh:
        head = fh.read(33)
    if len(head) < 33 or head[:8] != b"\x89PNG\r\n\x1a\n":
        return None
    if head[12:16] != b"IHDR":
        return None
    width, height, bit_depth, color_type = struct.unpack(">IIBB", head[16:26])
    return width, height, bit_depth, color_type


def png_has_alpha(path: Path, color_type: int) -> bool:
    """color type 带 alpha，或者存在 tRNS 透明块（调色板 / 灰度 + 透明）。"""

    if color_type in ALPHA_COLOR_TYPES:
        return True
    with path.open("rb") as fh:
        data = fh.read()
    return b"tRNS" in data


def parse_size(value: str) -> float:
    return float(value.split("x")[0])


def parse_scale(value: str) -> float:
    return float(value.rstrip("x"))


def check_appiconset(directory: Path, problems: list[str]) -> None:
    contents_path = directory / "Contents.json"
    try:
        data = json.loads(contents_path.read_text(encoding="utf-8"))
    except FileNotFoundError:
        problems.append(f"{contents_path}: 缺少 Contents.json")
        return
    except json.JSONDecodeError as exc:
        problems.append(f"{contents_path}: JSON 解析失败（{exc}）")
        return

    images = data.get("images")
    if not isinstance(images, list) or not images:
        problems.append(f"{contents_path}: images 为空")
        return

    referenced: set[str] = set()
    for index, image in enumerate(images):
        filename = image.get("filename")
        size = image.get("size")
        scale = image.get("scale", "1x")
        if not filename or not size:
            problems.append(f"{contents_path}: 第 {index} 项缺少 filename/size")
            continue
        referenced.add(filename)

        png = directory / filename
        if not png.exists():
            problems.append(f"{png}: Contents.json 引用了它，但文件不存在")
            continue

        header = read_png_header(png)
        if header is None:
            problems.append(f"{png}: 不是有效的 PNG")
            continue

        width, height, _bit_depth, color_type = header
        expected = parse_size(size) * parse_scale(scale)
        if abs(width - expected) > 0.5 or abs(height - expected) > 0.5:
            problems.append(
                f"{png}: 实际 {width}x{height}，但 Contents.json 要求 "
                f"{size}@{scale} = {expected:g}x{expected:g}"
            )

        if abs(expected - 1024) < 0.5 and png_has_alpha(png, color_type):
            problems.append(
                f"{png}: 1024 图标带 alpha 通道，App Store 上传会被拒（需要去掉透明背景）"
            )

    # 目录里多出来的 png 不会被使用，但会进仓库 / 增加包体，也算问题
    for extra in directory.iterdir():
        if extra.is_file() and extra.suffix.lower() == ".png" and extra.name not in referenced:
            problems.append(f"{extra}: 没有被 Contents.json 引用（多余文件）")


def check_imageset(directory: Path, problems: list[str]) -> None:
    contents_path = directory / "Contents.json"
    try:
        data = json.loads(contents_path.read_text(encoding="utf-8"))
    except FileNotFoundError:
        problems.append(f"{contents_path}: 缺少 Contents.json")
        return
    except json.JSONDecodeError as exc:
        problems.append(f"{contents_path}: JSON 解析失败（{exc}）")
        return

    for index, image in enumerate(data.get("images") or []):
        filename = image.get("filename")
        if not filename:
            continue  # 允许留空的槽位
        if not (directory / filename).exists():
            problems.append(f"{directory / filename}: 引用了不存在的文件（第 {index} 项）")


def main(argv: list[str]) -> int:
    catalog = Path(argv[1]) if len(argv) > 1 else DEFAULT_CATALOG
    if not catalog.exists():
        print(f"✗ 找不到 Asset Catalog：{catalog}")
        return 1

    problems: list[str] = []
    sets = [p for p in list(catalog.rglob("*.imageset")) + list(catalog.rglob("*.appiconset")) if p.is_dir()]
    appicons = [p for p in sets if p.name.endswith(".appiconset")]

    if not appicons:
        problems.append(f"{catalog}: 没有任何 *.appiconset（App 图标不会被打进 Assets.car）")

    for directory in appicons:
        check_appiconset(directory, problems)
    for directory in sets:
        if not directory.name.endswith(".appiconset"):
            check_imageset(directory, problems)

    print(f"检查 {catalog}：{len(appicons)} 个 appiconset，{len(sets) - len(appicons)} 个 imageset")
    if problems:
        print(f"发现 {len(problems)} 个问题：")
        for problem in problems:
            print(f"  ✗ {problem}")
        return 1
    print("  ✓ 图标资源检查通过")
    return 0


if __name__ == "__main__":
    sys.exit(main(sys.argv))
