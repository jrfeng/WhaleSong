# Whale Song

<p align="right"><a href="README.md">简体中文</a> · <b>English</b></p>

A local music player for macOS. Point it at your music folders and it takes care of organizing, playback, and the system media keys and Now Playing panel. Everything stays on your Mac — no network, no account, no telemetry.

<p align="center">
  <img src="assets/screenshots/main-window-en.jpg" width="880" alt="Whale Song main window">
</p>

<p align="center">
  <a href="https://github.com/jrfeng/WhaleSong/releases/latest"><img src="https://img.shields.io/github/v/release/jrfeng/WhaleSong?label=Download&style=for-the-badge" alt="Download the latest release"></a>
  &nbsp;
  <img src="https://img.shields.io/badge/macOS-14%2B-000000?style=for-the-badge" alt="macOS 14+">
  &nbsp;
  <img src="https://img.shields.io/badge/license-GPL--3.0-blue?style=for-the-badge" alt="GPL-3.0 License">
</p>

## Download

Grab the latest `WhaleSong-x.y.zip` from **[Releases](https://github.com/jrfeng/WhaleSong/releases/latest)**, unzip it, and drag `WhaleSong.app` into Applications.

The app is ad-hoc signed and not notarized, so Gatekeeper may block it on first launch. **Right-click the app → Open**, or run:

```bash
xattr -dr com.apple.quarantine /Applications/WhaleSong.app
```

Requires macOS 14 or later.

## Features

**Library**

- Drag a folder onto the window, use *Import Music Folder* from the toolbar, or double-click an audio file in Finder; if the folder has subfolders, Whale Song asks whether to include them first, with a *Merge folders* option to either merge them into the current folder or create one folder entry per subfolder
- Recursive folder scanning with path-based deduplication; rescan and mark missing files, delete records without touching the files
- Reads title, artist, album, genre, composer, year, track number, duration, sample rate, channels, bitrate, and embedded artwork
- iCloud Drive support: cloud-only files get a badge and are downloaded before playback, turning into a green checkmark once local; music folders stored in iCloud show a cloud-drive badge in the sidebar
- Sidebar: All Tracks / Favorites / Albums / Artists / Recently Added / Most Played / Folders, with search and multi-column sorting; music folders can be reordered by dragging

**Playback**

- Queue, shuffle, and three repeat modes (off / all / one)
- Floating player bar with progress, volume, mute, and favorite — content scrolls behind the glass
- Queue sidebar: inspect, clear, remove, double-click to jump
- Restores the last queue and playback position on launch (without auto-playing)

**Now Playing**

- Full-window overlay inside the main window, with aurora / breathing backgrounds colored from the artwork
- Seven spectrum styles: mirrored, blocks, bars, dots, ribbon, ridges, radial — switch by right-clicking or in Settings
- A glass close button appears when the pointer moves, and `Esc` exits; the progress bar and playback controls fade out after 5 seconds of pointer inactivity and come back on movement

**Playlists**

- Create, rename, delete, and add songs; playlist names must be unique, and playlists in the sidebar can be reordered by dragging
- Export and import playlists as JSON, so they travel between machines

**System integration**

- Now Playing in Control Center and the menu bar, plus keyboard media keys
- Live output device, sample rate, channels, and system volume
- Automatically pauses when another app starts playing, and resumes when it stops

**Interface and localization**

- Native SwiftUI; system liquid glass on macOS 26+, falling back to system materials on older systems; follows light and dark appearance
- Chinese and English interface, switchable in *Settings → General → Language* (takes effect after relaunch)
- Tracks without artwork can use an initial + gradient placeholder, or the default note icon (*Settings → Playback → Artwork Placeholder*)

## Player Screenshots

Seven spectrum styles. Switch them by right-clicking in the player or in Settings.

**Mirror**

![Mirror](assets/screenshots/spectrum-mirrored-en.jpg)

**Blocks**

![Blocks](assets/screenshots/spectrum-blocks-en.jpg)

**Bars**

![Bars](assets/screenshots/spectrum-bars-en.jpg)

**Dots**

![Dots](assets/screenshots/spectrum-dots-en.jpg)

**Ribbon**

![Ribbon](assets/screenshots/spectrum-ribbon-en.jpg)

**Ridges**

![Ridges](assets/screenshots/spectrum-ridges-en.jpg)

**Radial**

![Radial](assets/screenshots/spectrum-radial-en.jpg)

## Build from source

Running it needs **macOS 14+**; building from source needs a **full Xcode 26+** installation (verified with Xcode 27.2) — Command Line Tools alone are not enough, since SwiftData and SwiftUI macros require the Xcode toolchain and the liquid glass APIs need the macOS 26 SDK or later.

```bash
git clone https://github.com/jrfeng/WhaleSong.git
cd WhaleSong
./build.sh                 # release build, icon generation, bundling, ad-hoc signing
open build/WhaleSong.app
```

You can also open `WhaleSong.xcodeproj` in Xcode, select the `WhaleSong` scheme, and press `⌘R`. The project file is generated by `Tools/generate_project.py`, so rerun it after adding or removing source files:

```bash
python3 Tools/generate_project.py
```

Run the tests:

```bash
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer \
  xcodebuild -project WhaleSong.xcodeproj -scheme WhaleSong \
  -configuration Debug -derivedDataPath build/DiagDerived test
```

## Data and privacy

- Library: `~/Library/Application Support/WhaleSong/WhaleSong.store` (SwiftData SQLite)
- Preferences (volume, repeat, shuffle, last playback position, interface language): system `UserDefaults`
- No network access, no accounts, no telemetry; artwork is read from the files themselves

## Known limitations

- Playback depends on AVFoundation: MP3 / AAC / M4A / ALAC / WAV / AIFF / FLAC / CAF and friends; no WMA, OGG, APE, or DSD
- No online catalog, lyrics, or artwork downloads
- Playlists only use the app's own JSON format, no M3U / XSPF export
- iCloud downloads show no percentage progress (the system doesn't provide one)
- No SMB or other network locations yet
- Not sandboxed or notarized for the App Store

## Links

- [Releases](https://github.com/jrfeng/WhaleSong/releases) — downloads and changelogs
- [Issues](https://github.com/jrfeng/WhaleSong/issues) — bug reports and feedback
- [AGENTS.md](AGENTS.md) · [docs/agent/](docs/agent/) — development docs for AI coding agents

## License

[GPL-3.0](LICENSE) © 2026 jrfeng

Versions 0.3.2 and earlier remain available under the MIT license.
