<p align="center">
  <img src="Resources/AppIcon-Master.png" alt="Auralis App Icon" width="128" height="128" />
</p>

<h1 align="center">Auralis</h1>

<p align="center">
  <strong>A tiny macOS music hub with serious headphone EQ, spatial audio, and synced lyrics.</strong>
</p>

<p align="center">
  <img alt="macOS 14.2+" src="https://img.shields.io/badge/macOS-14.2%2B-black?logo=apple&logoColor=white" />
  <img alt="Apple Silicon" src="https://img.shields.io/badge/Apple%20Silicon-arm64-FF0033" />
  <img alt="Swift 6" src="https://img.shields.io/badge/Swift-Native%20AppKit%20%2B%20SwiftUI-F05138?logo=swift&logoColor=white" />
  <img alt="Zero Dependencies" src="https://img.shields.io/badge/Dependencies-Zero-28C864" />
  <a href="https://github.com/NonBytes/auralis/actions/workflows/ci.yml"><img alt="CI" src="https://github.com/NonBytes/auralis/actions/workflows/ci.yml/badge.svg" /></a>
  <a href="LICENSE"><img alt="MIT License" src="https://img.shields.io/badge/License-MIT-blue" /></a>
</p>

---

**Auralis** is a lightweight, 100% native macOS music hub and real-time 64-bit CoreAudio DSP studio built with Swift, AppKit, SwiftUI, CoreAudio Process Taps, Accelerate, and `WKWebView` — with **no Electron** and **zero third-party package dependencies**.

Control **YouTube Music**, **Spotify**, **Apple Music**, **TIDAL**, and **Local Lossless files** in one place while routing your music — or **all macOS audio** — through a studio-grade Parametric EQ, AutoEQ headphone correction (with live audio preview), and Binaural Spatial Audio engine — with live **Codec / Bitrate + `LUFS · dBTP · GR`** status pills, **3-line click-through Desktop Lyrics** (Original + Romaji + Translation), and a **floating PEQ Guide**.

> **Just a hobby project:** Auralis is a personal side project I built for fun to solve my own everyday listening quirks — no big team, no roadmap promises, just something made by a music lover for fellow music lovers. Feel free to use it, fork it, or send PRs!

<p align="center">
  <img src="docs/assets/peq-studio-screenshot.jpg" alt="Auralis Audio & Parametric EQ Studio over live TIDAL spectrum" width="960" />
</p>

## Documentation

- **[Website & Docs (EN / TH)](https://nonbytes.github.io/auralis/)** — Bilingual landing page, install guide, features, shortcuts, and API reference
- **[Features](docs/FEATURES.md)** — 5-source hub, TIDAL Desktop, Local Lossless player, Bit-Perfect Bypass, 64-bit PEQ/FIR/Spatial DSP, Lyrics, Ambient Mixer, Stats & more
- **[API & Automation](docs/API.md)** — Localhost HTTP API, `auralis-cli`, `auralis://` URL scheme & Raycast Script Commands
- **[Keyboard Shortcuts](docs/SHORTCUTS.md)** — In-app and customizable global hotkeys

---

## Installation

### Requirements
- **macOS 14.2 (Sonoma) or newer**
- **Apple Silicon (`arm64`)** *(Intel Macs can build from source)*

### Option 1: Homebrew (Recommended)

```bash
brew tap NonBytes/auralis https://github.com/NonBytes/auralis
brew trust --cask nonbytes/auralis/auralis
brew install --cask auralis
```

To upgrade or completely uninstall (including local settings and caches):

```bash
brew upgrade --cask auralis
brew uninstall --zap --cask auralis
```

### Option 2: Direct Download (GitHub Releases)

1. Download the latest `Auralis-<version>-arm64.dmg` (or `.zip`) from [GitHub Releases](https://github.com/NonBytes/auralis/releases).
2. *(Optional)* Verify integrity against `SHA256SUMS.txt`:
   ```bash
   shasum -a 256 -c SHA256SUMS.txt --ignore-missing
   ```
3. Drag **Auralis.app** to `/Applications`.
4. Because Auralis is currently ad-hoc signed without paid Apple Developer ID notarization, if macOS Gatekeeper blocks first launch, run:
   ```bash
   xattr -dr com.apple.quarantine /Applications/Auralis.app
   ```

### Option 3: Build from Source

Requires Xcode Command Line Tools (`swift`).

```bash
git clone https://github.com/NonBytes/auralis.git
cd auralis

# Build release bundle at dist/Auralis.app
./scripts/build-app.sh

# Or build, install to /Applications/Auralis.app, and launch
./scripts/build-app.sh --install --open

# Run unit tests (PEQ parser, math, FIR unity-gain, AutoEQMatcher, URL scheme, sample-rate matching, Cloud Sync merge)
swift test
```

### Optional: TIDAL Now Playing Helper

Auralis routes **TIDAL Desktop** audio through 64-bit DSP out of the box (make sure **Exclusive Mode** is turned **off** inside TIDAL settings).

Because `TIDAL.app` has no AppleScript dictionary and macOS `MediaRemote` restricts third-party access, displaying track metadata and controlling playback uses two **optional** steps:

1. **Metadata, artwork & live stream** (third-party [`media-control`](https://github.com/ungive/media-control) CLI, BSD-3-Clause — kept external so Auralis stays zero-dependency):
   ```bash
   brew tap ungive/media-control && brew trust ungive/media-control && brew install media-control
   ```
   Then click **Re-check** inside the TIDAL tab (`media-control · Live`).
2. **Background switching after playing Spotify / Apple Music** *(optional)*: macOS `MediaRemote` only sends commands to the active player, so resuming a paused `TIDAL.app` silently in the background requires granting **Accessibility** to **Auralis** via the **Grant** button inside the `media-control · Live` popover (without it, Auralis brings `TIDAL.app` forward when you press Play).

> **Note:** `media-control` is maintained externally by `ungive` and relies on macOS `MediaRemote`. If a future macOS update changes `MediaRemote`, Auralis's 64-bit DSP, Signal Path, and meters for TIDAL will keep working regardless. See [Features & TIDAL Troubleshooting](docs/FEATURES.md#tidal-desktop-setup--troubleshooting).

---

## Permissions & Privacy

On first launch (and after app updates), Auralis presents a **Permissions & Audio Access** guide before triggering any macOS system dialog:

- **System Audio Recording** *(required for 64-bit DSP)*: Used exclusively by macOS CoreAudio Process Taps for real-time in-memory EQ, Spatial Audio, and metering. **Auralis never records, saves, or uploads audio.**
- **App Automation** *(optional)*: Requested only if you control Spotify or Apple Music from Auralis.
- **No Accessibility Permission Required**: System-wide hotkeys use native Carbon `RegisterEventHotKey`.

For a complete breakdown of every network endpoint, permission, and local data path, see [SECURITY.md](SECURITY.md).

---

## Security & License

- **Security & Privacy Policy**: See [SECURITY.md](SECURITY.md)
- **Contributing & Releases**: See [CONTRIBUTING.md](CONTRIBUTING.md)
- **Ambient Sound Credits**: See [Ambient/CREDITS.md](Ambient/CREDITS.md)
- **License**: Released under the [MIT License](LICENSE)
