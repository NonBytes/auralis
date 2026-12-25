<p align="center">
  <img src="Resources/AppIcon-Master.png" alt="Auralis App Icon" width="128" height="128" />
</p>

<h1 align="center">Auralis</h1>

<p align="center">
  <strong>Native macOS 64-bit Hi-Fi Music Hub &amp; System-Wide Audio DSP Studio</strong>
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

**Auralis** is a lightweight, 100% native macOS music hub and real-time 64-bit CoreAudio DSP studio built with Swift, AppKit, SwiftUI, Swift Charts, CoreAudio Process Taps, Accelerate, and `WKWebView` — with **no Electron** and **zero third-party package dependencies**.

Control **YouTube Music**, **Spotify**, **Apple Music**, and **Local Lossless files** from a single cohesive desktop experience while routing your music — or **all macOS audio** — through a studio-grade 64-bit Parametric EQ, AutoEQ headphone correction, and Binaural Spatial Audio engine.

## Features

### 4-Source Unified Music Hub (`⌥⌘1` / `⌥⌘2` / `⌥⌘3` / `⌥⌘4`)
- **YouTube Music, Spotify, Apple Music & Local Lossless**: Instant source switcher with zero-flicker deck transitions, in-app Apple Music library/catalog search, and unified toolbar live transport controls (`● App · Track | ⏮ ⏸ ⏭ | 🔊`) that always control whichever source is playing across tabs.
- **Local Lossless File Player (`⌥⌘4`)**: Native `AVAudioSourceNode` pull engine supporting **FLAC, ALAC, WAV, AIFF, M4A, MP3, AAC & CAF** with drag-and-drop file/folder import, persistent library, search & format filter chips (`All | Hi-Res | FLAC | ...`), shuffle/repeat, album artwork & ambient backdrop, live **Signal Path** readout, **Live Output Levels** (L/R peak meter with `-48 .. 0 dB` scale & `UNITY 0.0 dB` / `GR` / `CLIP`), **Library Overview** (format breakdown bar & Finder reveal), and **track spec tiles** (`Codec`, `Bit Depth`, `Sample Rate`, `Est. Bitrate`, `File Size`, `Channels`).
- **Bit-Perfect Bypass & Auto-Match DAC Sample Rate**: Toggle direct Unity `0.0 dB` bypass for local playback while keeping the read-only **Live 64-bit FFT spectrum & peak meters** active, and automatically switch your CoreAudio output device's sample rate to match the playing track.
- **Smart Exclusive Playback & Auto-Follow**: Pressing play in any source automatically pauses the others (never launching closed apps) and syncs Lyrics, Notch HUD, Mini Player, Media Keys, Listening Stats, and Discord RPC.

### 64-bit CoreAudio Process Tap DSP Studio (`⇧⌘E`)
- **Flexible Audio Routing**:
  - **Selected Apps Mode**: Routes YouTube Music, Spotify, Apple Music, plus any custom macOS apps you pick (Safari, Chrome, Arc, TIDAL, Qobuz, VLC, IINA, Discord, etc.).
  - **All Mac Audio (System-Wide DSP)**: Processes all macOS audio globally with optional per-app exclusions and automatic self-exclusion to guarantee zero feedback loops.
- **Simple EQ & Pro Parametric EQ (`Simple | Pro`)**:
  - **Simple EQ (Default)**: Friendly 10-band classic graphic EQ (`31 Hz – 16 kHz`) with 12 one-click sound presets (`Flat`, `Bass Boost`, `Vocal`, `Treble`, `Warm`, `Pop`, `Rock`, `Electronic`, `Classical`, `Acoustic`, `Late Night`, `Cinema`), automatic anti-clip headroom preamp, quick Bass/Treble tone sliders, and Spatial Sound selector — seamlessly sharing the same 64-bit DSP engine as Pro mode.
  - **Pro Parametric EQ Studio**: Up to **20 bands (24 cascaded stages)** with 8 filter types (`PK`, `LSQ`, `HSQ`, `LPF`, `HPF`, `BP`, `NO`, `AP`) and selectable **`12 / 24 / 48 dB/oct`** slopes on `LPF`/`HPF`.
  - **Per-Channel & Mid/Side EQ (`L+R / L / R / M / S`)**: Independently sculpt stereo, left/right driver balance, center vocals (`Mid`), or width/ambience (`Side`) with color-coded curves and nodes.
  - **Dynamic EQ (`D`)**: Per-band level-dependent compression/expansion (`-12` to `+12 dB` range, `-48` to `0 dBFS` threshold) with real-time band-pass sidechain detection.
  - **Linear-Phase FIR / Convolution (`FIR`)**: Real-time Uniform Partitioned Overlap-Save FFT engine (`vDSP_fft_zrip`, up to **8,192 taps** at zero audio-thread allocations) supporting `.wav`, `.aif`, and `.flac` impulse responses with waveform preview, auto-resampling, and Wet/Dry mix.
  - **Auto-EQ Curve Matcher (`Match`)**: Greedy peaking-filter optimizer + coordinate-descent refinement that fits EQ bands directly from measured FR CSV/TXT data (REW / squig.link) against `Harman Over-Ear 2018`, `Flat`, or `Warm Tilt` targets.
  - **Interactive Pro Graph**: Draggable nodes (`⌥-Drag` or scroll wheel for Q, double-click empty space to add a band), hover `Hz / dB` readout, **Pre-EQ & Post-EQ FFT**, **Peak Hold**, **Harman target overlay**, **Phase response (`±180°`)**, Slot A/B ghost curve (`⌘B`), live DAC sample-rate math, click-to-type numeric inputs, **Undo/Redo (`⌘Z` / `⇧⌘Z`)**, **Solo Band (`S`)**, headroom peak warning badge, **Equal-Loudness A/B Match (`EQ-L`)**, and **Drag & Drop `.txt`** import.
  - **AutoEQ Cloud Browser**: Instant search, **mini curve preview before applying**, and 1-click import across 8,850+ headphone/IEM correction profiles, plus batch folder `.txt` import, rename/duplicate/export `.txt`, and Menu Bar quick switcher.
  - **Per-Device & Per-App Auto-PEQ Bindings**: Automatically applies your preferred EQ profile whenever you switch output devices, Hub sources (YouTube Music / Spotify / Apple Music / Local Lossless), or external macOS apps (Chrome, VLC, TIDAL, etc.).
- **64-bit Binaural Spatial Audio**: `Off | Studio | Cinema | Concert` modes with `Depth` plus 5 fine-tuning parameters (`Room Size`, `Stage Width`, `Decay / Air`, `Wall Damping`, `Vocal Focus`).
- **Audiophile Toolkit & Listening Comfort**: BS2B / Jan Meier Crossfeed, Stereo Width, Triode Tube Warmth, L/R Balance, Channel Swap, Mono fold-down, Loudness Normalization, **Night Mode (Late-Night Soft Compressor)**, **Safe Listening Guard & Headphone Volume Cap** (via CoreAudio transport detection), **Audio Ducking (`⌃⌥D`)**, Live Accelerate FFT RTA + Gain Reduction / Clip LED meter, built-in 64-bit Test Tone Generator (**with optional Process Through Active PEQ** & safety limiter), and Double-Blind ABX Listening Test (with **Equal-Loudness Match**).
- **Zero-Lag Controls**: Instant 0 ms optimistic Volume & Seek updates with precompiled AppleScript subroutines on a dedicated `userInteractive` queue for Spotify & Apple Music, plus throttled media-first JS updates for YouTube Music.

### Immersive Playback, Analytics & Productivity
- **Listening Stats (`⇧⌘S`)**: 100% private local listening history across all 4 sources with interactive Swift Charts (**Listening Activity** Bar/Area graph, **24h Listening Rhythm**, **Artist Share** donut chart), **Peak Listening & 30-Day Top Artists insights**, Top Tracks, Top Artists, Daily Streak, **Wrapped Card PNG export**, **CSV/JSON export**, and Recently Played (also replayable across all streaming apps via **Command Palette `⌘K`**).
- **Synced Lyrics (`⇧⌘K`), Dual-Line Desktop Lyrics & Cinema Mode (`⇧⌘N`)**: Floating synced lyrics via LRCLIB with **persistent offline disk cache** (up to 500 tracks), per-track sync offset, **Romaji transliteration**, **bilingual translation (`TH / EN / JA / KO / ZH`)**, **hover-line Moment Bookmarks**, **`.lrc` export**, **All Bookmarks Browser**, and customizable **Click-Through Dual-Line Desktop Lyrics Overlay**; full ambient Now Playing Cinema Mode with live 30fps RTA visualizer.
- **Per-Track Auto-Memory & Quick Mood Modes**: Save per-song `Volume`, `Playback Speed`, `Intro/Outro Skip`, and `EQ Profile` (auto-applied on replay via the Track Memory Manager or `⌘K`), plus 1-click **Mood Modes** (`Coding`, `Late Night`, `Podcast`, `Cinema`, or custom) combining EQ, Night Mode, Spatial, Crossfeed, and Ambient.
- **Offline Ambient Soundscapes Mixer**: Seamless looping **Rain, Brown Noise, Pink Noise, Wind, Ocean & Fireplace** mixer backed by real recorded [Pixabay soundscapes](Ambient/CREDITS.md) (streamed locally with low RAM and procedural synth fallback) plus 4 quick scenes (`Focus Rain`, `Deep Study`, `Cozy Night`, `Ocean Breeze`) and custom saved mixes.
- **Notch / Top-Bar Dynamic HUD, Mini Player (`⇧⌘M`), Menu Bar Audio Bars & Smart Dock Menu**: Sleek floating artwork/track HUD, borderless PiP Mini Player, animated **Menu Bar mini equalizer bars** with quick **Simple EQ / Output / Mood / Duck** strip, **live album-art Dock icon**, **actionable macOS song notifications** (`Play/Pause`, `Next`, `Bookmark`), and right-click Dock controls.
- **Focus & Sleep Timers + A-B Loop (`⌥⌘L`)**: Pomodoro focus timer (**auto-start chosen Ambient scene & Warm EQ during Focus**), sleep timer (countdown, **End of Track / After N tracks**, optional **Sleep Mac when done**) with smooth 4.5s fade-out, and section A-B looping.
- **Power User Essentials**: **Cross-App Song Jumper** (`Open in YouTube Music / Spotify / Apple Music`), Spotlight-style Command Palette (`⌘K`), **ListenBrainz & Last.fm scrobbling** across all 3 apps, SponsorBlock MV skipping, Audio-Only mode (`⇧⌘A`), Shareable Track/Lyric Cards, Discord Rich Presence, **Localhost HTTP API + `scripts/auralis-cli` companion**, **Full iCloud Drive / Folder Sync & JSON Backup** (profiles, bindings, stats, track memories, bookmarks & ambient mixes), VoiceOver accessibility labels, Guided Permissions Setup, and built-in GitHub Releases Update Checker.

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

To upgrade to the latest release:

```bash
brew upgrade --cask auralis
```

To completely uninstall (including local settings and caches):

```bash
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

---

## Permissions & Privacy

On first launch (and after app updates), Auralis presents a **Permissions & Audio Access** guide before triggering any macOS system dialog:

- **System Audio Recording** *(required for 64-bit DSP)*: Used exclusively by macOS CoreAudio Process Taps to run real-time in-memory EQ, Spatial Audio, and metering. **Auralis never records, saves, or uploads audio.**
- **App Automation** *(optional)*: Requested only if you control Spotify or Apple Music from Auralis.
- **No Accessibility Permission Required**: System-wide hotkeys use native Carbon `RegisterEventHotKey`.

For a complete breakdown of every network endpoint, permission, and local data path, see [SECURITY.md](SECURITY.md).

---

## Localhost HTTP API

Enable in **Settings → General → Local Remote API** (disabled by default; binds strictly to `127.0.0.1`, default port `26538`). Designed for Raycast, Apple Shortcuts, Stream Deck, and personal scripts.

```bash
curl -s http://127.0.0.1:26538/api/status
```

| Endpoint | Description |
| --- | --- |
| `GET /api/status` | Full JSON status (track, source, DSP, PEQ, Spatial, timers) |
| `GET /api/play` \| `/api/pause` \| `/api/playpause` | Playback transport control |
| `GET /api/next` \| `/api/previous` \| `/api/like` \| `/api/mute` | Track navigation, like, and mute toggle |
| `GET /api/volume?value=0..100` | Set active source volume |
| `GET /api/source?app=youtubeMusic\|spotify\|appleMusic` | Switch active music app |
| `GET /api/peq/toggle` \| `/api/peq/slot?slot=A\|B` | Toggle PEQ or switch comparison slot |
| `GET /api/peq/profile?name=<query>` \| `/api/profiles` | Activate or list PEQ profiles |
| `GET /api/peq/preamp?value=-4.5\|auto=true` | Set preamp dB or apply recommended Auto-Preamp |
| `GET /api/peq/headroom` | Check `maxPeakDB`, `overshootDB`, and recommended preamp at live DAC rate |
| `GET /api/peq/solo?band=1\|clear=true` | Solo a 1-based band (band-pass audition) or clear solo |
| `GET /api/peq/fir?enabled=true\|false&mix=0..1` | Toggle FIR convolution and adjust Wet/Dry mix |
| `GET /api/peq/bindings` | List per-device and per-app PEQ bindings |
| `GET /api/spatial?mode=off\|studio\|cinema\|concert` | Set Binaural Spatial Audio mode |
| `GET /api/dsp/scope?mode=selectedApps\|systemWide` | Switch DSP audio routing scope |
| `POST /api/nightmode?enabled=true\|false` | Toggle Late-Night Compressor |
| `POST /api/ambient?scene=focus-rain\|off=true` | Apply Ambient scene or stop |
| `POST /api/mood?name=coding\|late-night\|podcast\|cinema` | Apply 1-click Mood Mode macro |
| `POST /api/duck?enabled=true\|false` | Duck volume to 15% or restore |
| `POST /api/focus?action=start\|break\|cancel&minutes=25` | Control Pomodoro Focus timer |
| `POST /api/lyrics/desktop?enabled=true\|false` | Toggle Desktop Lyrics overlay |
| `GET /api/stats/summary` \| `/api/track/memory` | Monthly stats & active track memory |

A zero-dependency CLI wrapper is also included at [`scripts/auralis-cli`](scripts/auralis-cli):

```bash
./scripts/auralis-cli status
./scripts/auralis-cli mood late-night
./scripts/auralis-cli duck
./scripts/auralis-cli focus start 25
```

### Custom URL Scheme (`auralis://`) & Raycast

Control Auralis from Raycast, Apple Shortcuts, Notion, Obsidian, or Terminal **without enabling the HTTP API**:

- Playback: `auralis://play`, `pause`, `playpause`, `next`, `previous`, `volume/60`, `duck`
- Sources & DSP: `auralis://source/spotify` (or `youtube`, `apple`, `local`), `mood/coding`, `ambient/focus-rain`, `nightmode`, `peq/toggle`, `peq/profile?name=HD%20800`
- Timers & Views: `auralis://focus/start?minutes=25`, `focus/stop`, `lyrics`, `desktop-lyrics`, `library/bookmarks`, `stats`, `show`
- Ready-to-use Raycast Script Commands live in [`extras/raycast/`](extras/raycast/README.md).

---

## Keyboard Shortcuts

### In-App Shortcuts
| Action | Shortcut |
| --- | --- |
| Command Palette | `⌘K` |
| Switch YouTube Music / Spotify / Apple Music / Local Lossless | `⌥⌘1` / `⌥⌘2` / `⌥⌘3` / `⌥⌘4` |
| Audio & PEQ Studio | `⇧⌘E` |
| Swap PEQ Compare Slot (A ↔ B) | `⌘B` |
| Toggle Synced Lyrics | `⇧⌘K` |
| Now Playing Cinema Mode | `⇧⌘N` |
| Listening Stats (Wrapped & Charts) | `⇧⌘S` |
| Toggle Mini Player | `⇧⌘M` |
| Toggle Audio-Only Mode | `⇧⌘A` |
| Toggle Always on Top | `⇧⌘T` |
| A-B Section Loop | `⌥⌘L` |
| Copy Clean Song Link | `⇧⌘C` |
| Close Secondary Windows / Popups | `Esc` |
| Hide to Menu Bar (keep playing) | `⌘W` |
| Settings | `⌘,` |

### Global Shortcuts (customizable in Settings)
| Action | Default Shortcut |
| --- | --- |
| Play / Pause | `⌃⌥Space` |
| Next / Previous Track | `⌃⌥→` / `⌃⌥←` |
| Toggle Mini Player | `⌃⌥M` |
| Show / Hide Main Window | `⌃⌥Y` |
| Toggle PEQ ON / OFF | `⌃⌥E` |
| Switch PEQ Slot (A ↔ B) | `⌃⌥S` |
| Toggle Ambient Mixer | `⌃⌥A` |
| Toggle Desktop Lyrics | `⌃⌥L` |
| Duck Audio (15%) | `⌃⌥D` |

---

## Security & License

- **Security & Privacy Policy**: See [SECURITY.md](SECURITY.md)
- **Contributing & Releases**: See [CONTRIBUTING.md](CONTRIBUTING.md)
- **Ambient Sound Credits**: See [Ambient/CREDITS.md](Ambient/CREDITS.md)
- **License**: Released under the [MIT License](LICENSE)
