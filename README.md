```text
████████╗██╗██████╗ ███████╗███╗   ███╗ █████╗ ██████╗ ██╗  ██╗███████╗
╚══██╔══╝██║██╔══██╗██╔════╝████╗ ████║██╔══██╗██╔══██╗██║ ██╔╝██╔════╝
   ██║   ██║██║  ██║█████╗  ██╔████╔██║███████║██████╔╝█████╔╝ ███████╗
   ██║   ██║██║  ██║██╔══╝  ██║╚██╔╝██║██╔══██║██╔══██╗██╔═██╗ ╚════██║
   ██║   ██║██████╔╝███████╗██║ ╚═╝ ██║██║  ██║██║  ██║██║  ██╗███████║
   ╚═╝   ╚═╝╚═════╝ ╚══════╝╚═╝     ╚═╝╚═╝  ╚═╝╚═╝  ╚═╝╚═╝  ╚═╝╚══════╝
```

<p align="center">
  <img src="assets/icon/tidemarks_256.png" alt="Tidemarks Logo" width="128" height="128">
</p>

<p align="center">
  <strong>Local-first, private bookmark synchronization bridge for Safari (iCloud), Chromium browsers, and Firefox on macOS — plus optional E2EE extension sync for Windows &amp; Linux.</strong><br>
  Keep using each browser's native bookmarks — zero third-party servers, zero tracking.
</p>

<p align="center">
  <a href="https://tidemarks-app.vercel.app">
    <img src="https://img.shields.io/badge/Website-tidemarks--app.vercel.app-0ea5e9?style=for-the-badge" alt="Website">
  </a>
  <a href="https://github.com/matiashenaol/tidemarks/releases/latest">
    <img src="https://img.shields.io/badge/Download-v1.0.0_macOS-1E6FA8?style=for-the-badge&logo=apple&logoColor=white" alt="Download v1.0.0">
  </a>
  <a href="https://buy.polar.sh/polar_cl_maLxVPh5NOD1UNKFMwbmtbJoItJv12dW4c7rG12hxRp">
    <img src="https://img.shields.io/badge/Support_Tidemarks-Polar.sh-EC4899?style=for-the-badge&logo=heart&logoColor=white" alt="Support Tidemarks on Polar">
  </a>
  <img src="https://img.shields.io/badge/macOS-14.0%2B-0E4A7B?style=for-the-badge" alt="macOS 14.0+">
</p>

---

## Overview

**Tidemarks** is a native macOS desktop application written in Swift and SwiftUI that bridges your local bookmark libraries across **Safari**, **Google Chrome**, **Brave**, **Firefox**, **Microsoft Edge**, **Vivaldi**, **Arc**, and **Opera / Opera GX**.

Install via Homebrew on macOS:

```bash
brew tap matiashenaol/tidemarks https://github.com/matiashenaol/tidemarks.git && brew install --cask tidemarks
```

Instead of replacing your browser's native bookmarks with a third-party cloud service, Tidemarks runs entirely on your Mac, compares bookmark trees incrementally, and applies only the minimal changes needed — letting iCloud Sync, Google Sync, Brave Sync, and Firefox Sync continue working normally.

## Features

- **Incremental, Bidirectional & Idempotent Sync:** Compares each browser's current tree against its last synchronized snapshot and emits minimal `create`, `update`, `move`, and `remove` operations. Running sync repeatedly with no changes performs zero writes and creates zero duplicates.
- **Stable Internal Identity:** Assigns each logical bookmark a persistent `tidemarks_id` mapped to each browser's native identifier (`WebBookmarkUUID` in Safari, bookmark `id` in Chrome/Brave). URLs are never used as identity, so intentional duplicate URLs in different folders are preserved.
- **Safe First Sync:** First synchronization performs a deterministic union across browsers without deleting anything, matching items only when `(kind, title, normalized URL, folder path)` all match simultaneously.
- **Deterministic Conflict Handling (No Silent Overwrites):**
  - Same edit on both sides → applied once.
  - Incompatible edits to the same node → **recorded as unresolved**, previous value preserved, nothing silently overwritten.
  - Delete vs. edit → keeps the edited version to prevent data loss and records the decision.
- **Mass-Deletion Safety Brake:** Pauses and requires explicit confirmation if a sync would remove more than 10 items or more than 10% of a browser's library.
- **Automatic Local Backups & Restore:** Creates a timestamped local backup of each browser before writing any changes, with one-click restore in the UI.
- **Official Chromium API:** Connects to Chrome and Brave via a minimal Manifest V3 extension + local Native Messaging host (`tidemarks-bridge`), using `chrome.bookmarks` so Google Sync / Brave Sync metadata (`sync_metadata`, `checksum`) is never corrupted.
- **Surgical Safari Plist Handling:** Edits only `BookmarksBar` and `BookmarksMenu` while Safari is closed, preserving `WebBookmarkUUID`, unknown fields (including iCloud `Sync`/`ServerID`), Reading List, and History, with temp-file validation and atomic replacement.

## Architecture

```text
┌────────────────────────────────────────────────────────────────┐
│                     Tidemarks.app (SwiftUI)                    │
│  ┌──────────────┐   ┌──────────────────┐   ┌────────────────┐  │
│  │  Native UI   │──▶│  TidemarksCore   │──▶│  SQLite State  │  │
│  │ (Overview,   │   │  (3-way Merger,  │   │  (ID Maps,     │  │
│  │  Conflicts,  │   │   Reconciler,    │   │   Snapshots,   │  │
│  │  Backups)    │   │   Safety Brake)  │   │   History)     │  │
│  └──────────────┘   └────────┬─────────┘   └────────────────┘  │
│                              │                                 │
│              ┌───────────────┴───────────────┐                 │
│              ▼                               ▼                 │
│      ┌──────────────┐               ┌────────────────┐         │
│      │ SafariStore  │               │  BridgeServer  │         │
│      │ (Plist +     │               │  (Unix Socket  │         │
│      │  Atomic Swap)│               │   chmod 0600)  │         │
│      └──────┬───────┘               └───────┬────────┘         │
└─────────────┼───────────────────────────────┼──────────────────┘
              │                               │
              ▼                               ▼
  ~/Library/Safari/                   tidemarks-bridge
  Bookmarks.plist                 (Native Messaging Host)
                                              │
                              ┌───────────────┴───────────────┐
                              ▼                               ▼
                      Chrome Extension                Brave Extension
                     (chrome.bookmarks)              (chrome.bookmarks)
```

## Cross-Device Sync (iPhone, iPad & Windows)

Tidemarks runs on your Mac and bridges your native browser libraries locally. Because it stays 100% compatible with each browser's built-in sync:

- **iPhone & iPad:** Turn on **iCloud Safari Bookmarks** on your Mac and iOS devices — changes synced into Safari by Tidemarks automatically appear on iPhone and iPad.
- **Windows, Linux & Android (Standalone Extension E2EE Mode):** Install **Tidemarks Bridge (v1.2.0+)** on Chrome, Brave, Edge, Firefox, Vivaldi, or Opera and enable the **Cloud E2EE** tab (AES-256-GCM encrypted vault stored in your own Google Drive `appDataFolder`, Private GitHub Gist, or WebDAV server — zero Tidemarks servers). On Windows + iPhone, pair Chrome/Edge with Apple's official *iCloud Bookmarks* extension to push to iOS Safari too.

## Privacy & Local-First Design

- **Zero network requests:** Tidemarks has no backend, no analytics, no crash reporters, and makes no outbound network connections.
- **100% local state:** Identity maps, snapshots, conflict logs, and backups live solely in `~/Library/Application Support/Tidemarks/`.
- **Owner-only IPC:** The local Unix domain socket (`bridge.sock`) is restricted to `0600` (current user only).
- **Dynamic paths only:** No hardcoded user paths, credentials, or environment-specific configuration exist anywhere in the codebase.

## Installation

### From the Release DMG (macOS 14.0+, Apple Silicon & Intel)

1. Download the `.dmg` for your Mac from [GitHub Releases](https://github.com/matiashenaol/tidemarks/releases/latest) (`arm64` for Apple Silicon M1–M4, `x86_64` for Intel).
2. Drag **Tidemarks.app** into `/Applications`.
3. Because this release is signed ad-hoc (not notarized with an Apple Developer ID yet), right-click `Tidemarks.app` → **Open** → **Open** on first launch.
4. Connect your browsers using the built-in **Setup Guide** (zero manual terminal or Native Messaging configuration required):
   - **Safari (with iCloud Sync for iPhone & iPad):**
     1. Click **Open macOS Settings** in Tidemarks and enable **Full Disk Access** for `Tidemarks.app` (detected live automatically).
   - **Chrome, Brave, Edge, Vivaldi, Arc & Opera (1-click):**
     1. Click **Install from Chrome Web Store** in Tidemarks to open **[Tidemarks Bridge](https://chromewebstore.google.com/detail/tidemarks-bridge/johhmhdmhmjoinhfenonfkmadnphefbb)** directly in your browser. Tidemarks configures the local connection automatically in the background.

### Building from Source

Requires macOS 14+ and Swift 6+ (Xcode Command Line Tools are sufficient):

```bash
git clone <repository-url>
cd tidemarks
swift test
./scripts/build.sh
./scripts/create_dmg.sh
```

## Requirements, Limitations & Project Status

Tidemarks aims for complete technical honesty about what is verified today and what remains experimental:

| Area | Status | Notes |
|---|---|---|
| Core sync engine (merge, idempotency, conflicts, mass-delete brake, backup/restore) | **Verified** | 9 automated `swift-testing` unit & integration tests passing |
| Safari plist surgery (UUID preservation, `Sync`/`ServerID`, Reading List isolation, atomic swap) | **Verified on fixtures** | 3 automated `swift-testing` tests passing against realistic binary plists |
| Safari real library + iCloud Sync | **Supported** | Requires user-granted Full Disk Access and Safari closed while writing. Triggers macOS native Reading List sync hook so iCloud pushes changes to iPhone/iPad automatically. |
| Chrome & Brave extension + Native Messaging | **Implemented** | Uses official `chrome.bookmarks` API. Requires loading unpacked in Developer Mode until published to the Chrome Web Store. |
| Auto-sync background daemon | **Out of scope for MVP** | Manual **Preview & Sync Now** only in v1.0.0. |
| Code signing & Notarization | **Ad-hoc only** | Not signed with an Apple Developer ID certificate yet (right-click → Open on first launch). |
| Architecture | **`x86_64` verified** | Built and tested on macOS 15.8.3 (`x86_64`). Apple Silicon Macs can run via Rosetta 2 or compile natively from source. |

## Capturing Real App Screenshots

macOS Screen Recording permissions prevent automated terminal captures without explicit user approval. To capture screenshots for your fork or release notes:

1. Open `release/Tidemarks.app`.
2. Press `⌘⇧4`, then `Space`, and click the Tidemarks window.
3. Save the PNGs in `assets/screenshots/`.

## Support Tidemarks

Tidemarks is free, local-first, and built independently. If it saves you time keeping Safari, Chrome, and Brave in sync, you can support its development:

[![Support Tidemarks on Polar](https://img.shields.io/badge/Support_Tidemarks-Polar.sh-0E4A7B?style=for-the-badge&logo=heart&logoColor=white)](https://buy.polar.sh/polar_cl_maLxVPh5NOD1UNKFMwbmtbJoItJv12dW4c7rG12hxRp)

## Privacy Policy

See [PRIVACY.md](PRIVACY.md).

## License

All Rights Reserved (Source-Available for personal, non-commercial use only) — see [LICENSE](LICENSE).
