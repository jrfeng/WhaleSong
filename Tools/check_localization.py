#!/usr/bin/env python3
"""String Catalog 体检脚本。

用法：
    python3 Tools/check_localization.py                  # 只检查 catalog 自身
    python3 Tools/check_localization.py --derived-data build/LocDerived
                                                         # 额外把编译器产出的
                                                         # .stringsdata 与实际 catalog 对账

退出码：0 = 通过，1 = 有错误。
"""

import argparse
import glob
import json
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
RESOURCES = ROOT / "WhaleSong" / "Resources"
LOCALIZABLE = RESOURCES / "Localizable.xcstrings"
INFOPLIST = RESOURCES / "InfoPlist.xcstrings"

SOURCE_LANGUAGE = "zh-Hans"
TARGET_LANGUAGES = ("en", "zh-Hant", "ja", "de", "fr", "es", "ko")

# 运行时才查找、编译器无法静态提取的 key（条件表达式里的文案）
MANUAL_KEYS = {
    "显示播放列表",
    "取消静音",
}

# 格式占位符：%lld %@ %d %f 都归一成类型；%1$@ 保留位置
SPEC_RE = re.compile(r"%(?:(\d+)\$)?(lld|ld|d|@|\.\d+f|f|lf|%)")


def specifiers(text: str) -> list[str]:
    """返回格式占位符类型序列；%% 不计入。位置参数按出现顺序比较。"""
    out = []
    for positional, kind in SPEC_RE.findall(text):
        if kind == "%":
            continue
        out.append(kind)
    return out


def load_catalog(path: Path) -> dict:
    if not path.exists():
        return {}
    return json.loads(path.read_text(encoding="utf-8")).get("strings", {})


def check_entry(key: str, entry: dict, language: str, errors: list[str]) -> None:
    loc = entry.get("localizations", {}).get(language)
    if not loc:
        errors.append(f"[缺翻译] {key!r} 没有 {language}")
        return

    key_specs = specifiers(key)

    def check_value(value: str, where: str) -> None:
        value_specs = specifiers(value)
        if key_specs != value_specs:
            errors.append(
                f"[占位符不一致] {key!r} ({where}): 源 {key_specs} vs 译 {value_specs} -> {value!r}"
            )

    if "variations" in loc:
        plural = loc["variations"].get("plural", {})
        if not plural:
            errors.append(f"[复数缺失] {key!r} 只有 variations 但没有 plural")
            return
        for category in ("one", "other"):
            unit = plural.get(category, {}).get("stringUnit")
            if not unit:
                errors.append(f"[复数缺失] {key!r} 缺 {category}")
                continue
            check_value(unit.get("value", ""), category)
    else:
        unit = loc.get("stringUnit")
        if not unit or not unit.get("value"):
            errors.append(f"[空翻译] {key!r}")
            return
        check_value(unit["value"], "stringUnit")


def collected_source_keys(derived_data: Path) -> tuple[set[str], set[str]]:
    """从编译器 .stringsdata 里收集 App target 的 key，返回 (keys, 含复数的 key 无关)。"""
    keys: set[str] = set()
    pattern = str(derived_data / "**" / "*.stringsdata")
    files = glob.glob(pattern, recursive=True)
    if not files:
        raise SystemExit(f"找不到 .stringsdata：{pattern}（先跑一次 xcodebuild build）")
    for file in files:
        try:
            data = json.loads(Path(file).read_text(encoding="utf-8"))
        except Exception:
            continue
        source = data.get("source", "")
        if "/WhaleSong/" not in source or "/WhaleSongTests/" in source:
            continue
        for entries in data.get("tables", {}).values():
            for entry in entries:
                keys.add(entry["key"])
    return keys


def main() -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--derived-data", type=Path, default=None,
                        help="传入后额外和编译器提取的 key 对账")
    args = parser.parse_args()

    errors: list[str] = []
    warnings: list[str] = []

    localizable = load_catalog(LOCALIZABLE)
    info = load_catalog(INFOPLIST)

    if not localizable:
        errors.append("[致命] Localizable.xcstrings 为空或不存在")

    for language in TARGET_LANGUAGES:
        for key, entry in localizable.items():
            check_entry(key, entry, language, errors)
        for key, entry in info.items():
            check_entry(key, entry, language, errors)

    if args.derived_data:
        source_keys = collected_source_keys(args.derived_data)
        catalog_keys = set(localizable)
        missing = sorted(source_keys - catalog_keys - MANUAL_KEYS)
        extra = sorted(catalog_keys - source_keys - MANUAL_KEYS)
        if missing:
            errors.append(f"[catalog 缺 key] 源码里有但 catalog 没有：{len(missing)} 条")
            errors.extend(f"    + {key}" for key in missing)
        if extra:
            warnings.append(f"[僵尸 key] catalog 里有但源码已不再引用：{len(extra)} 条")
            warnings.extend(f"    - {key}" for key in extra)

    for line in warnings:
        print("WARN", line)
    for line in errors:
        print("ERROR", line)

    total = len(localizable) + len(info)
    if errors:
        print(f"\n失败：{len(errors)} 个错误 / {total} 条 entry")
        return 1
    print(f"通过：{total} 条 entry，目标语言 {'、'.join(TARGET_LANGUAGES)} 全覆盖")
    if warnings:
        print(f"（有 {len(warnings)} 条警告）")
    return 0


if __name__ == "__main__":
    sys.exit(main())
