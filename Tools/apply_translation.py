#!/usr/bin/env python3
"""把 Tools/translations/<locale>.json 合并进两个 String Catalog。

翻译文件格式：
{
  "locale": "ja",
  "strings": { "中文 key": "译文" },
  "info": { "CFBundleName": "译文" }
}

同一个文件里的 strings 只写普通文案；catalog 中带复数的条目会把
同一条译文同时写入 one / other（适用于日语等无复数变化的语言）。
"""
import argparse
import json
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
RESOURCES = ROOT / "WhaleSong" / "Resources"


def apply(path: Path, translations: dict, plurals: dict, locale: str) -> None:
    catalog = json.loads(path.read_text(encoding="utf-8"))
    missing = []
    for key, entry in catalog["strings"].items():
        value = translations.get(key)
        if value is None:
            missing.append(key)
            continue
        locs = entry.setdefault("localizations", {})
        en = locs.get("en", {})
        if "variations" in en:
            plural = en["variations"].get("plural", {})
            values = plurals.get(key)
            if values is None:
                values = {category: value for category in plural}
            locs[locale] = {
                "variations": {
                    "plural": {
                        category: {
                            "stringUnit": {"state": "translated", "value": values[category]}
                        }
                        for category in plural
                    }
                }
            }
        else:
            locs[locale] = {"stringUnit": {"state": "translated", "value": value}}
    if missing:
        raise SystemExit(f"{path.name}: 缺少 {len(missing)} 条翻译：{missing[:8]}")
    path.write_text(json.dumps(catalog, ensure_ascii=False, indent=2) + "\n", encoding="utf-8")


def main() -> None:
    parser = argparse.ArgumentParser()
    parser.add_argument("translation", type=Path)
    args = parser.parse_args()
    data = json.loads(args.translation.read_text(encoding="utf-8"))
    locale = data["locale"]
    apply(RESOURCES / "Localizable.xcstrings", data.get("strings", {}), data.get("plurals", {}), locale)
    apply(RESOURCES / "InfoPlist.xcstrings", data.get("info", {}), {}, locale)
    print(f"已写入 {locale}: {len(data.get('strings', {}))} 条界面文案 / {len(data.get('info', {}))} 条 plist 文案")


if __name__ == "__main__":
    main()
