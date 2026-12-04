# QuickFind

**Everything for macOS** — A blazing-fast, collapsible-sidebar native macOS productivity suite combining local file search, multi-engine translation, screenshot & annotation studio, desktop screen recording (MP4 trim/compress), and deep disk/app cleaning — built in 100% pure native Swift.

English | [简体中文](./README.zh-CN.md)

![Platform](https://img.shields.io/badge/platform-macOS%2014%2B-black)
![Swift](https://img.shields.io/badge/Swift-6.0-F05138?logo=swift&logoColor=white)
![Zero Dependencies](https://img.shields.io/badge/dependencies-zero-brightgreen)
![License](https://img.shields.io/badge/license-MIT-blue)

---

## Why QuickFind?

Windows users have long loved **Everything** for its sub-millisecond filename search with wildcards and regular expressions. On macOS, Spotlight often hides developer directories, build artifacts (`.apk`, `.ipa`, `dist`), and system paths—and lacks instant regex/glob filtering.

**QuickFind** brings the **Everything** experience natively to macOS, with zero third-party dependencies and a tiny memory footprint, while adding two everyday power tools right inside the same launcher: **instant multi-engine translation** and a **deep app uninstaller & cache cleaner**.

---

## Key Features

### 1. Instant "Everything-Style" File Search
- **Sub-10ms Search Across 1M+ Files**: Multi-core breadth-first POSIX scanner (`opendir`/`readdir` using `d_type` directly without per-file `lstat` overhead), persisted as a compact binary index for instant cold starts.
- **Real-Time `FSEvents` Sync (`O(1)` Incremental Updates)**: Newly compiled `.ipa`/`.apk` artifacts, downloads, renames, and deletions appear or vanish within ~0.2 seconds.
- **Zero "Ghost" Files**: Top candidates are verified on disk in `< 0.5 ms` before rendering, automatically pruning externally deleted files.
- **Rich Query Syntax**:
  - **Substrings & Multi-Keyword AND**: `report 2026`
  - **Wildcards (Glob)**: `*.apk`, `app*.ipa`, `log_?.txt`
  - **Auto-Detected Regex**: `^README`, `\.swift$`, `^(foo|bar)`, `\d+` (or press `⌘R` for full regex mode)
  - **Exclusions**: `config !backup`
  - **Path & Type Filters**: `Projects/ build`, `dir:`, `file:`, `ext:md,json`
  - **Direct Path Navigation (`Go to Folder`)**: Paste or type any path (`/private/tmp/...`, `/etc/hosts`, `~/Library/...`, or `file:///...`)—even outside indexed folders—to open it directly, browse directory contents, press `Tab` to drill down, or automatically jump to the nearest existing parent folder if a temp file was cleaned up.

### 2. 1-Step Multi-Engine Translation (`⌥ + T`)
- Summon directly into an **auto-expanding, scrollable multi-line text box** (`⌥ + T` or `Left ⌥ × 2`), or type `fy <text>` / `t <text>` directly in search.
- Queries **5 engines concurrently** side-by-side:
  - **DeepSeek AI** (OpenAI-compatible API, preserves full multi-paragraph structure)
  - **Google Translate** (Free, `POST` support for long multi-paragraph articles)
  - **Youdao Dictionary** (Free word/phrase definitions)
  - **MyMemory** (Free multilingual cross-reference)
  - **macOS Offline Dictionary** (`DictionaryServices`, zero-latency offline lookup)
- Built-in native macOS text-to-speech (`🔊`) and instant `↵` / `⌘1–5` copy shortcuts.

### 3. Screenshot & Annotation Studio (`⌥ + A` / `⌥ + ⇧ + A`)
- **Region & Fullscreen Capture**: Native `ScreenCaptureKit` Retina capture with crosshair selection HUD and live `W × H` pixel badge.
- **Clipboard-First Workflow**: Captures automatically copy to the macOS clipboard (`⌘V` anywhere immediately), and also supports pasting any clipboard image (`⌘V`) or opening disk images for annotation/conversion.
- **Full Annotation Suite**: Freehand brush, circle/ellipse, rectangle, arrow, banner/inline titles, mosaic pixelation, customizable text watermarks (corner, center, or diagonal tile), multi-color palette, stroke width, and undo/redo.
- **Multi-Format & Compression**: Export as **PNG, JPG, WebP, or HEIC** in **Original** or **Compressed** mode (quality slider + scale presets with live size comparison), save to a customizable default folder (`⌘S`), or Save As (`⇧⌘S`).

### 4. Desktop Screen Recorder & MP4 Video Studio (`⌥ + R`)
- **Fullscreen & Region Recording**: Hardware-accelerated `ScreenCaptureKit` → H.264/AAC `.mp4` recording at 24/30/60 FPS with optional system audio & microphone, floating recording timer HUD, and click-through region frame.
- **Built-in Trim & Compress Editor**: Native `AVPlayer` preview, visual filmstrip dual-handle trim timeline, and one-click MP4 compression presets (`Original`, `Balanced 1080p`, `Compact 720p`, `Ultra-Compact 540p`).

### 5. Deep Disk Cleaner & App Uninstaller (`⌘ + D`)
- **Smart Cache Scanner**: Reclaims tens of GBs from Xcode `DerivedData`, `.dartServer`, Gradle, npm/pnpm/Cargo/Homebrew caches, AI coding tools, browsers, and media editors—strictly preserving logins, passwords, and chat databases.
- **App Deep Uninstaller & Orphan Detector**: Inspects `.app` bundles alongside all 12 hidden `~/Library` locations (`Containers`, `Group Containers`, `Application Support`, `Caches`, `Preferences`, `Saved Application State`, `LaunchAgents`, etc.) for complete removal or leftover cleanup of previously trashed apps.
- **Large Files Radar**: Instantly surfaces forgotten `.dmg`, `.iso`, `.apk`, `.hprof`, and video files (`≥ 100 MB / 500 MB / 1 GB`).

---

## Search Syntax Cheat Sheet

| Query Example | Meaning |
| :--- | :--- |
| `invoice.pdf` | Substring match (exact & prefix matches ranked first) |
| `*.apk` / `build_*.ipa` | Wildcard (`*` and `?`) matching |
| `^README` / `\.ts$` | Automatic regular expression matching |
| `config !test` | Match `config` while excluding `test` |
| `Projects/ release` | Token containing `/` matches against full file path |
| `dir: tools` | Match directories only (`file:` for files only) |
| `ext:swift,md` | Filter by one or more file extensions |
| `fy Hello world` | Instant multi-engine translation (`fy `, `t `, `tr `) |

---

## Keyboard Shortcuts

| Shortcut | Action |
| :--- | :--- |
| `Left ⌘ × 2` or `⌘ + ⇧ + Space` | Summon / hide **File Search** globally |
| `⌥ + T` (or `Left ⌥ × 2`) | Summon / hide **Translator** directly in 1 step |
| `⌥ + A` / `⌥ + ⇧ + A` | **Region Screenshot** / **Fullscreen Screenshot** globally |
| `⌥ + R` | Start / stop **Desktop Screen Recording** (MP4) globally |
| `⌃ + 1` ~ `⌃ + 5` | Switch sidebar modules (Search / Translate / Capture / Recorder / Cleaner) |
| `⌘ + \` | Toggle collapsible left sidebar |
| `↵` (Enter) | Open selected file (or copy primary translation) |
| `⇧ + ↵` | Insert newline in multi-line input box |
| `⌘ + ↵` | Reveal selected file in Finder |
| `⌘ + C` | Copy selected file's full path |
| `⌘ + Y` | Native macOS Quick Look preview |
| `⌘ + ⌫` (Delete) | Move selected file to Trash (0ms instant UI sync) |
| `⌘ + T` | Toggle between File Search and Translation mode |
| `⌘ + D` | Open Disk Cleaner & Deep App Uninstaller |
| `⌘ + R` / `⌘ + I` / `⌘ + P` | Toggle Regex / Case-Sensitive / Full-Path matching |
| `⌘ + ,` | Open Settings |

---

## Build & Install

### Requirements
- macOS 14.0 (Sonoma) or later (Apple Silicon & Intel supported)
- Xcode 16+ or Swift 6.0+ Command Line Tools

### Quick Build & Install to `/Applications`

```bash
git clone https://github.com/GreenJoson/QuickFind.git
cd QuickFind
chmod +x scripts/build-app.sh
./scripts/build-app.sh --install
open -a /Applications/QuickFind.app
```

### Run Unit Tests

```bash
swift test
```

> **Tip on Permissions**: Standard key-combo shortcuts (`⌘ + ⇧ + Space` and `⌥ + T`) work globally out of the box via Carbon `RegisterEventHotKey` with **zero permissions**. If you use single-modifier double-tap triggers (`Left ⌘ × 2` or `Left ⌥ × 2`), grant **Input Monitoring** in `System Settings → Privacy & Security → Input Monitoring`.

---

## Architecture Overview

- **Zero External Dependencies**: Pure Apple frameworks (`SwiftUI`, `AppKit`, `CoreServices/FSEvents`, `Carbon`, `CoreGraphics`, `Quartz`, `AVFoundation`, `ServiceManagement`, `Darwin/POSIX`).
- `Sources/QuickFind/Engine/` — Lock-protected in-memory index, zero-`lstat` parallel BFS scanner, `FSEvents` watcher, glob/regex compiler, and concurrent translation engine.
- `Sources/QuickFind/Cleaner/` — `fts_open` physical block size scanner, 12-location `~/Library` app residual resolver, orphan detector, and path safety guardrails.
- `Sources/QuickFind/System/` — Hybrid Carbon + `CGEventTap` global hotkey manager and `NSCache` native file icon cache.
- `Sources/QuickFind/UI/` — Floating `NSWindow` launcher, auto-expanding scrollable `NSTextView`, Quick Look controller, Cleaner window, and Settings window.

---

## License

Released under the [MIT License](./LICENSE).
