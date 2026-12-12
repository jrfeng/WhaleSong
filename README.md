# Whale Song

[简体中文](README.zh-Hans.md) | English

![version](https://img.shields.io/badge/version-0.4.15-blue)
![required](https://img.shields.io/badge/required-macOS14+-blue)
![license](https://img.shields.io/badge/license-GPL--3.0-blue)

A local music player for macOS. Point it at your music folders and it takes care of organizing, playback, and the system media keys and Now Playing panel. Everything stays on your Mac — no network, no account, no telemetry.

Interface available in English, 简体中文, 繁體中文, 日本語, Deutsch, Français, Español, 한국어.

<p align="center">
  <img src="assets/screenshots/main-window-en.jpg" width="880" alt="Whale Song main window">
</p>

## Player Screenshots

Seven spectrum styles. Switch them by right-clicking in the player or in Settings.

<p align="center">
  <img src="assets/screenshots/spectrum-mirrored-en.jpg" width="880" alt="Whale Song main window">
</p>

**Spectrum style setting:**

<p align="center">
  <img src="assets/screenshots/settings-spectrum-en.jpg" width="500" alt="Spectrum style setting">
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

- Drag a folder onto the window or use *Import Music Folder* from the toolbar; if the folder has subfolders, Whale Song asks whether to include them first, with a *Merge folders* option to either merge them into the current folder or create one folder entry per subfolder
- Recursive folder scanning with path-based deduplication; rescan and mark missing files, delete records without touching the files
- Reads title, artist, album, genre, composer, year, track number, duration, sample rate, channels, bitrate, and embedded artwork
- iCloud Drive support: cloud-only files get a badge and are downloaded before playback, turning into a green checkmark once local; music folders stored in iCloud show a cloud-drive badge in the sidebar
- Sidebar: All Tracks / Favorites / Albums / Artists / Recently Added / Most Played / Folders, with search and multi-column sorting; music folders can be reordered by dragging
- Network volumes (SMB / WebDAV / NFS mounted via Finder) can be imported as regular folders; volume renames are remapped automatically, unmounted volumes no longer mark tracks as missing, and imports/scans can be cancelled

**Playback**

- Queue, shuffle, and three repeat modes (off / all / one)
- Right-click a track and choose “Play Next” to queue it right after the current song
- Floating player bar with progress, volume, mute, and favorite — content scrolls behind the glass
- Queue sidebar: inspect, clear, remove, drag to reorder, jump to the current song, double-click to play
- Restores the last queue and current track on launch, starting from 0 (without auto-playing)

**Now Playing**

- Full-window overlay inside the main window, with aurora backgrounds colored from the artwork
- Seven spectrum styles: mirrored, blocks, bars, dots, ribbon, ridges, radial — switch by right-clicking or in Settings
- A glass close button appears when the pointer moves, and `Esc` exits; the progress bar and playback controls fade out after 5 seconds of pointer inactivity and come back on movement

**Playlists**

- Create, rename, delete, and add songs; playlist names must be unique, playlists in the sidebar can be reordered by dragging, and songs inside a playlist can be reordered too
- Export and import playlists as JSON, so they travel between machines

**System integration**

- Now Playing in Control Center and the menu bar, plus keyboard media keys
- Live output device, sample rate, channels, and device switching
- Pauses when 3.5 mm or Bluetooth headphones disconnect (*Settings → General → Headphones*)
- Automatically pauses when another app starts playing, and resumes when it stops

**Interface and localization**

- Native SwiftUI; system liquid glass on macOS 26+, falling back to system materials on older systems; follows light and dark appearance
- Tracks without artwork can use an initial + gradient placeholder, or the default note icon (*Settings → General → Artwork Placeholder*)

**Multilingual interface**

Eight interface languages are available:

| Language | Code |
|---|---|
| Simplified Chinese | `zh-Hans` |
| Traditional Chinese | `zh-Hant` |
| Japanese | `ja` |
| German | `de` |
| French | `fr` |
| Spanish | `es` |
| Korean | `ko` |
| English | `en` |

- Follows the system language by default; choose a specific language in *Settings → General → Language*
- A relaunch is required after changing the language
- Every interface string is translated, covering menus, settings, Now Playing, file info, playlist import/export, and error messages
- Traditional Chinese, Japanese, German, French, Spanish, and Korean use region-appropriate terminology; German, French, and Spanish include plural handling

## Build from source

Running it needs **macOS 14+**; building from source needs a **full Xcode 26+** installation (verified with Xcode 27.2) — Command Line Tools alone are not enough, since SwiftData and SwiftUI macros require the Xcode toolchain and the liquid glass APIs need the macOS 26 SDK or later.

```bash
git clone https://github.com/jrfeng/WhaleSong.git
cd WhaleSong
./build.sh                 # release build, icon generation, bundling, ad-hoc signing
open build/WhaleSong.app
```

You can also open `WhaleSong.xcodeproj` in Xcode, select the `WhaleSong` scheme, and press `⌘R`. The project uses Xcode synchronized folders, so new files under `WhaleSong/` and `WhaleSongTests/` are added to their targets automatically; no project regeneration step is needed.

Run the tests:

```bash
DEVELOPER_DIR=/Applications/Xcode.app/Contents/Developer \
  xcodebuild -project WhaleSong.xcodeproj -scheme WhaleSong \
  -configuration Debug -derivedDataPath build/DiagDerived test
```

## Data and privacy

- Library: `~/Library/Application Support/WhaleSong/WhaleSong.store` (SwiftData SQLite)
- Preferences (volume, repeat, shuffle, interface language): system `UserDefaults`
- No network access, no accounts, no telemetry; artwork is read from the files themselves

## Known limitations

- Supported playback formats follow AVFoundation on the running macOS: MP3, AAC, ALAC, WAV, AIFF, FLAC, CAF, and on newer systems Ogg/Opus as well. The full list is available in Settings → Library → Supported audio formats. WMA, APE, and DSD are not supported
- The format list is system-provided and is re-detected after a macOS upgrade; no app update is required
- No online catalog, lyrics, or artwork downloads
- Playlists only use the app's own JSON format, no M3U / XSPF export
- iCloud downloads show no percentage progress (the system doesn't provide one)
- The track list is not paginated or lazily loaded; very large playlists or music folders may lag when opening, searching, or sorting
- Network volume support is experimental and has not been fully tested. The app does not implement SMB/WebDAV itself; it relies on volumes mounted by macOS via Finder. Back up your library first
- Some high-bitrate Ogg/Vorbis files can produce brief, repeated audio dropouts if you seek immediately after launch, before the first playback. Playing first and then seeking avoids the issue; this is an AVFoundation Ogg/Vorbis limitation, not file corruption
- Not sandboxed or notarized for the App Store

## Links

- [Releases](https://github.com/jrfeng/WhaleSong/releases) — downloads and changelogs
- [Issues](https://github.com/jrfeng/WhaleSong/issues) — bug reports and feedback
- [AGENTS.md](AGENTS.md) · [docs/agent/](docs/agent/) — development docs for AI coding agents

## License

[GPL-3.0](LICENSE) © 2026 jrfeng
