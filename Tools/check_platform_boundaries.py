#!/usr/bin/env python3
"""检查共享核心代码是否引入了 macOS 专属模块。

不构建 iOS target，只守住边界：模型、播放、歌单、元数据等共享代码
必须继续能被移动端复用。新增共享文件时把它加入 SHARED_CORE。
"""
from pathlib import Path
import re
import sys

ROOT = Path(__file__).resolve().parent.parent
SHARED_CORE = [
    "WhaleSong/Models/Track.swift",
    "WhaleSong/Models/Playlist.swift",
    "WhaleSong/Models/LibraryFolder.swift",
    "WhaleSong/Models/Enums.swift",
    "WhaleSong/Services/PlayerController.swift",
    "WhaleSong/Services/CloudFileMonitor.swift",
    "WhaleSong/Services/AudioFormatSupport.swift",
    "WhaleSong/Services/AudioSpectrumTap.swift",
    "WhaleSong/Services/SpectrumAnalyzer.swift",
    "WhaleSong/Services/LibraryActions.swift",
    "WhaleSong/Services/PlaylistTransfer.swift",
    "WhaleSong/Utilities/StoreLocation.swift",
    "WhaleSong/Utilities/MetadataTextRepair.swift",
    "WhaleSong/Utilities/Formatting.swift",
]
FORBIDDEN_IMPORTS = [
    "AppKit", "Cocoa", "CoreAudio", "IOBluetooth", "MediaPlayer",
    "Carbon", "ServiceManagement", "UserNotifications",
]
FORBIDDEN_SYMBOLS = [
    "NSWorkspace", "NSApplication", "NSImage", "NSOpenPanel", "NSSavePanel",
    "NSEvent", "NSWindow", "NSStatusBar", "AudioObject", "AudioDevice",
    "IOBluetooth", "MPNowPlaying", "MPRemoteCommand",
]

def code_lines(text: str):
    for line in text.splitlines():
        stripped = line.strip()
        if stripped.startswith("//"):
            continue
        yield line

errors = []
for rel in SHARED_CORE:
    path = ROOT / rel
    if not path.exists():
        errors.append(f"{rel}: 文件不存在")
        continue
    text = path.read_text(encoding="utf-8")
    for line in code_lines(text):
        import_match = re.match(r"\s*import\s+([A-Za-z_][A-Za-z0-9_]*)", line)
        if import_match and import_match.group(1) in FORBIDDEN_IMPORTS:
            errors.append(f"{rel}: 引入了 macOS 专属模块 {import_match.group(1)}")
        for symbol in FORBIDDEN_SYMBOLS:
            if symbol in line:
                errors.append(f"{rel}: 使用了 macOS 专属 API {symbol}")
                break

if errors:
    print("平台边界检查失败：")
    for error in errors:
        print("  -", error)
    print("\n共享核心不应依赖 AppKit / Core Audio HAL / IOBluetooth 等 macOS 专属能力。")
    sys.exit(1)

print(f"通过：{len(SHARED_CORE)} 个共享核心文件未引入 macOS 专属模块。")
