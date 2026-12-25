# QuickFind

A native Swift app for macOS with local file search, translation, image preview, screenshot annotation, screen recording, video editing and disk cleanup.

English | [简体中文](./README.zh-CN.md) · [Changelog](./CHANGELOG.md) · [MIT license](./LICENSE)

![Platform](https://img.shields.io/badge/platform-macOS%2014%2B-black)
![Swift](https://img.shields.io/badge/Swift-6.0-F05138?logo=swift&logoColor=white)
![Zero Dependencies](https://img.shields.io/badge/dependencies-zero-brightgreen)
![License](https://img.shields.io/badge/license-MIT-blue)

---

## What's new in v2.2.21

Highlights since v2.2.9

| Feature | How it works |
| --- | --- |
| Faster file search | Search filenames in English or Chinese faster with the existing index. Ranking and highlighting stay the same. |
| In-place translation | Press `⌥↩` once or enable repeated-space translation and tap Space at least four times. QuickFind replaces Chinese text with English without sending the message. |
| Browser selection | Select text on a webpage to translate it. Mixed English text quoting a few Chinese characters translates into Chinese properly. The popup expands to fit longer translations and stays on the current display. You can copy the translation or listen to it. |
| Free engines first | Try free engines and local models before calling providers that require an API key. |
| Custom shortcuts | Assign global shortcuts to six actions in **Preferences → General**. |
| Screenshot history | Remove individual thumbnails, clear recent captures or clear the clipboard separately. Saved files stay intact. |
| File indexing | Save small changes separately and keep searching the previous index during a rebuild. |

## Key Features

In **Preferences → General → Global Hotkeys**, choose a preset or record a shortcut for search, translation, input translation, region capture, fullscreen capture or recording. Use F1–F20 or a combination containing Command, Option or Control. Esc cancels. If registration fails, the previous shortcut stays in place.

### 1. Instant "Everything-Style" File Search
- QuickFind checks the index every six hours by default and respects existing custom intervals. Searches keep using the last complete index during a rebuild. The initial scan exposes results in batches.
- Drag any result into chat apps, mail, browser upload areas or Finder. Files are copied and the original stays in place.
- FSEvents updates the index between scans. QuickFind saves a binary snapshot and a separate atomic delta for small changes. On launch it restores a matching pair and replays missed events. Automatic searches pause while the search window is hidden.
- New files can take several seconds to appear if macOS delays file events under load. Paste the full path to open a file before the index catches up.
- **Rich Query Syntax**:
  - **Substrings & Multi-Keyword AND**: `report 2026`
  - **Wildcards (Glob)**: `*.apk`, `app*.ipa`, `log_?.txt`
  - **Auto-Detected Regex**: `^README`, `\.swift$`, `^(foo|bar)`, `\d+` (or press `⌘R` for full regex mode)
  - **Exclusions**: `config !backup`
  - **Path & Type Filters**: `Projects/ build`, `dir:`, `file:`, `ext:md,json`
  - **Direct Path Navigation (`Go to Folder`)**: Paste or type any path (`/private/tmp/...`, `/etc/hosts`, `~/Library/...`, or `file:///...`)—even outside indexed folders—to open it directly, browse directory contents, press `Tab` to drill down, or automatically jump to the nearest existing parent folder if a temp file was cleaned up.

### 2. 1-Step Multi-Engine Translation (`⌥ + T`)
- Summon directly into an **auto-expanding, scrollable multi-line text box** (`⌥ + T` or `Left ⌥ × 2`), or type `fy <text>` / `t <text>` directly in search.
- In **Preferences → Translation**, enable the free-engine preference to try free engines and local Ollama first. If none are available or all fail, time out or return empty results, QuickFind tries enabled API key providers in order until one succeeds.
- With fallback off, enabled engines run side by side, including
  - **DeepSeek AI** (OpenAI-compatible API, preserves full multi-paragraph structure)
  - **Google Translate** (Free, `POST` support for long multi-paragraph articles)
  - **Youdao Dictionary** (Free word/phrase definitions)
  - **MyMemory** (Free multilingual cross-reference)
  - **macOS Offline Dictionary** (`DictionaryServices`, zero-latency offline lookup)
- Built-in native macOS text-to-speech (`🔊`) and instant `↵` / `⌘1–5` copy shortcuts.

- Enable browser selection translation in **Preferences → Translation** and allow QuickFind in macOS **Privacy & Security → Accessibility**. Selecting webpage text with the mouse sends it to enabled engines and opens a floating translation with copy and speech controls. With this option off, select text and press the translation shortcut manually.
- Enable repeated-space translation under **Preferences → Translation**. Commit the Chinese text first and tap Space four or more times in quick succession. The whole sequence triggers one translation when you stop. QuickFind removes the trigger spaces during replacement and recognizes automatic double-space periods.
- In supported text fields, press Option-Return once to translate selected Chinese text or the entire field into English. QuickFind checks the field, selection and original text before replacing it in place without a popup or sending the message. If direct insertion has no effect, it temporarily uses the clipboard to paste into the same field and restores the previous contents unless you copied something new.

### 3. Screenshot & Annotation Studio (`⌥ + A` / `⌥ + ⇧ + A`)
- Region capture freezes the display under the pointer first, then shows the selection panels above ordinary windows across Spaces. Cropping always uses the frozen image. For menus that close on keypress, use the three-second delay and then open the menu. macOS may restrict protected content.
- **Region & Fullscreen Capture**: Native `ScreenCaptureKit` Retina capture with crosshair selection HUD and live `W × H` pixel badge.
- Use × on a thumbnail or clear the recent capture list. Neither action deletes saved files or clears the clipboard. The toolbar trash can clears annotations. The separate clipboard action clears the current system clipboard after confirmation.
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
| `⌥ + T` (or `Left ⌥ × 2`) | Translate a selection or open the translator |
| `⌥ + ↩` | Translate selected Chinese or the whole input field into English |
| Space × 4 or more | Translate the current field when repeated-space translation is enabled |
| `⌥ + A` / `⌥ + ⇧ + A` | **Region Screenshot** / **Fullscreen Screenshot** globally |
| `⌥ + R` | Start / stop **Desktop Screen Recording** (MP4) globally |
| `⌃ + 1` ~ `⌃ + 6` | Switch sidebar modules (Search / Translate / Viewer / Capture / Recorder / Cleaner) |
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

## Configuration and privacy

- Browser selection and repeated-space translation are off by default. Input translation requires Accessibility access. Some apps and protected fields do not support reading or replacing text.
- Enabled online engines receive the text you translate. For offline use, enable only local engines that support your task.
- Enter your own API keys in **Preferences → Translation**. Personal keys, preferences and file indexes are excluded from this repository. Keep local configuration, logs and signing certificates out of commits.

## Build & Install

### Requirements
- macOS 14.0 (Sonoma) or later (Apple Silicon & Intel supported)
- Xcode 16+ or Swift 6.0+ Command Line Tools

### Quick Build & Install to `/Applications`

Save any unsaved captures or recordings first. The `--install` option quits a running copy of QuickFind. Omit it to build without installing.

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

QuickFind is distributed under the [MIT License](./LICENSE). You may use, modify, distribute and sell copies. Include the copyright and permission notices in all copies or substantial portions of the software. The software comes without warranty.

Third-party translation providers set their own terms and fees.
