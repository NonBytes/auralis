# Security & Privacy Policy

Auralis is designed to be **local-first, transparent, and zero-telemetry**. This document explains our security model, macOS permissions, outbound network connections, local data storage, and how to report security vulnerabilities.

## Supported Versions

Only the latest released minor version receives security fixes.

| Version | Supported |
| --- | --- |
| `1.x` (latest) | Yes |
| `< 1.0` | No |

---

## Reporting a Vulnerability

Please **do not** open public GitHub issues for security vulnerabilities.

1. Use GitHub Private Vulnerability Reporting:
   **https://github.com/NonBytes/auralis/security/advisories/new**
2. Include as much detail as possible:
   - Affected Auralis version and macOS version (`arm64` / `x86_64`)
   - Steps to reproduce or proof-of-concept
   - Expected impact and any suggested remediation
3. **Response targets**:
   - Initial acknowledgement within **72 hours**
   - Triage & fix plan within **7 days**
   - Coordinated disclosure once a patched release is published

---

## Privacy & Audio Processing Guarantees

### 100% Local Real-Time Audio DSP (No Recording or Uploads)
- Auralis uses macOS **CoreAudio Process Taps** (`CATapDescription` / `AudioHardwareCreateProcessTap`) to route playback audio through its 64-bit DSP kernel (`RealTimeDSPKernel`) for Parametric EQ, AutoEQ, Binaural Spatial Audio, Crossfeed, Loudness Normalization, and RTA visualization.
- Audio samples are processed strictly in RAM on the CoreAudio real-time thread and written directly to your selected macOS audio output device.
- **Auralis never records, saves to disk, fingerprints, or transmits your audio over any network.**
- In **All Mac Audio (System-Wide)** mode, Auralis always resolves and excludes its own process object (`kAudioHardwarePropertyTranslatePIDToProcessObject`) from the global tap to prevent audio feedback loops.

---

## macOS Permissions Model

Auralis requests the minimum permissions needed and avoids intrusive privileges:

| Permission | Info.plist Key | Required? | Purpose & Safeguards |
| --- | --- | --- | --- |
| **System Audio Recording** | `NSAudioCaptureUsageDescription` | Required for 64-bit DSP | Gated behind Auralis’s in-app **Permissions & Audio Access** screen keyed to the binary fingerprint; macOS is not prompted until you explicitly click **Grant System Audio Access**. |
| **App Automation** | `NSAppleEventsUsageDescription` | Optional (Spotify / Apple Music only) | Reads track metadata and sends Play/Pause, Skip, Seek, and Volume commands to `Spotify.app` or `Music.app`. Never auto-launches closed apps in the background. |
| **Notifications** | `UNUserNotificationCenter` | Optional | Displays local track-change banners when the main window is hidden. Can be disabled in Settings. |
| **Accessibility / Input Monitoring** | *(None)* | **Not used** | Global keyboard shortcuts use Carbon `RegisterEventHotKey` and require **zero** Accessibility permissions. |
| **Microphone / Camera / Contacts / Location** | *(None)* | **Not used** | Never requested or accessed. |

---

## Outbound Network Transparency

Auralis contains **zero analytics, zero telemetry, zero crash reporters, and zero third-party SDKs**. Every outbound connection is strictly feature-driven:

| Destination | When It Is Contacted | Data Sent |
| --- | --- | --- |
| `https://music.youtube.com` | When using the embedded YouTube Music `WKWebView` | Standard browser session handled by WebKit |
| `https://lrclib.net/api/*` | Only when Lyrics or Cinema Mode is open and a track plays | Track title, artist, album, duration |
| `https://translate.googleapis.com/translate_a/single` | Only when **Romaji** or **Translate** is explicitly enabled in Lyrics / Cinema | Lyric lines of the active track |
| `https://api.listenbrainz.org/1/submit-listens` | Only when **ListenBrainz Scrobbling** is enabled with your token | Track title, artist, album, timestamp, source app |
| `https://ws.audioscrobbler.com/2.0/` | Only when **Last.fm Scrobbling** is enabled with your API key, secret & session key | Track title, artist, album, timestamp, MD5 `api_sig` |
| `https://raw.githubusercontent.com/jaakkopasanen/AutoEq/*` | Only when you open the AutoEQ Cloud Browser / download a profile | Public GitHub raw file GET request |
| `https://sponsor.ajay.app/api/skipSegments/<prefix>` | Only when **SponsorBlock** is enabled on a YouTube Music track | Privacy-preserving first 4 hex chars of `SHA-256(videoId)` |
| `https://itunes.apple.com/search` | Only when searching Apple Music catalog or fetching Apple Music artwork | Search query / track & artist name |
| `https://api.github.com/repos/NonBytes/auralis/releases/latest` | On manual **Check for Updates…** or daily background check (toggleable in Settings) | `User-Agent: Auralis/<version>` only |
| Local Unix socket (`discord-ipc-0..9`) | Only when **Discord Rich Presence** is enabled in Settings | Track title, artist, album, timestamps to local Discord client |

---

## Localhost HTTP API Security

- The optional HTTP REST API (`LocalAPIServer`) is **disabled by default**.
- When enabled in Settings, it binds strictly to **IPv4 loopback (`127.0.0.1`)** via `NWEndpoint.hostPort(host: .ipv4(.loopback), ...)` and is never exposed to your LAN or the internet.
- **Note for multi-user or untrusted environments**: Any local process running on the same Mac can send commands to `127.0.0.1:<port>` while the API is enabled (it does not require a bearer token). Keep it disabled if untrusted local processes or users share your machine.

---

## Local Data Storage & Backups

All personal data remains on your Mac:

- **Listening History**: `~/Library/Application Support/Auralis/listening-history-v1.json`
- **Song Moment Bookmarks**: `~/Library/Application Support/Auralis/bookmarks.json`
- **Per-Track Auto-Memory**: `~/Library/Application Support/Auralis/trackMemory.json`
- **Offline Lyrics Cache**: `~/Library/Caches/com.nonbytes.auralis/lyrics-cache-v1.json` (up to 500 tracks)
- **Preferences, PEQ Profiles & Device Bindings**: macOS `UserDefaults` (`~/Library/Preferences/com.nonbytes.auralis.plist`)
- **Cloud Sync (Optional)**: `auralis-sync-v1.json` inside your chosen iCloud Drive or sync folder (profiles, bindings, and listening stats only — **never** auth tokens or cookies)
- **YouTube Music Web Session**: Standard WebKit storage (`~/Library/WebKit/com.nonbytes.auralis`)
- **JSON Backup & Restore**: Exports PEQ profiles, bindings, shortcuts, settings, lyrics offsets, and listening history only — **never exports login cookies, passwords, or auth tokens**.
- **Scrobbling Tokens**: If you enable ListenBrainz or Last.fm scrobbling, tokens/keys are stored locally in macOS `UserDefaults` and sent strictly to their respective official APIs over HTTPS.

To erase all local data cleanly, run:
```bash
brew uninstall --zap --cask auralis
```
or delete the paths listed above manually.

---

## Code Signing & Release Verification

- Official release artifacts (`.zip`, `.dmg`) are built cleanly from source in public GitHub Actions runners ([`.github/workflows/release.yml`](.github/workflows/release.yml)) and published alongside `SHA256SUMS.txt`.
- Current releases are **ad-hoc signed** (`codesign --force --deep --sign -`) rather than Apple Developer ID notarized. Always verify release checksums against `SHA256SUMS.txt` or build directly from source via `./scripts/build-app.sh`.
- On macOS, upgrading an ad-hoc signed build changes the binary CDHash, so macOS will ask to re-approve System Audio Recording access; Auralis detects binary updates automatically and shows its Permissions screen first.
