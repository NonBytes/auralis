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
| **Accessibility / Input Monitoring** | *(None)* | **Optional (TIDAL background resume only)** | Global shortcuts use Carbon `RegisterEventHotKey` with **zero** Accessibility permission. Accessibility is only requested if you click **Grant** inside the TIDAL helper popover to resume `TIDAL.app` silently via its `Playback` menu bar when another app owns MediaRemote. |
| **Microphone** | `NSMicrophoneUsageDescription` | **Optional (Room Noise Helper only)** | Never requested at launch. Only requested when you explicitly click **Measure Room Noise (2.5s)** in Mood Modes; audio buffers are reduced to RMS dBFS strictly in RAM and immediately discarded — never recorded, saved, or uploaded. |
| **Camera / Contacts / Location** | *(None)* | **Not used** | Never requested or accessed. |

---

## Outbound Network Transparency

Auralis contains **zero analytics, zero telemetry, zero crash reporters, and zero third-party SDKs**. Every outbound connection is strictly feature-driven:

| Destination | When It Is Contacted | Data Sent |
| --- | --- | --- |
| `https://music.youtube.com` | When using the embedded YouTube Music `WKWebView` | Standard browser session handled by WebKit |
| `https://lrclib.net/api/*` | Only when Lyrics or Cinema Mode is open and a track plays | Track title, artist, album, duration |
| `https://api.mymemory.translated.net/get` | Only when **Translate** is explicitly enabled in Lyrics (**Romaji** runs 100% offline) | Deduplicated lyric lines & detected language pair of the active track |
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
- **Bearer token authentication (256-bit)**: Every request requires `Authorization: Bearer <token>` (or `X-Auralis-Token`), verified with constant-time comparison. Tokens are generated with `SecRandomCopyBytes`, stored in **macOS Keychain**, can be rotated anytime in Settings, and are **never exported** in backups or Cloud Sync.
- **Browser CSRF & DNS rebinding defense**: No `Access-Control-Allow-Origin` header is sent. Any request carrying an `Origin` header, a cross-site `Sec-Fetch-Site` header, or a non-loopback `Host` header is rejected with `403 Forbidden`.
- **Method, header & DoS hardening**: Only `GET` (reads) and `POST` (mutations) are permitted (`405` otherwise); duplicate security headers, malformed/proxy URIs, `NaN`/`Inf` numbers, URIs > 2 KB, and headers > 8 KB are rejected; idle sockets time out after 3 seconds; and requests are capped at **60 / 10 seconds** (`429`).
- All responses include `X-Content-Type-Options: nosniff`, `X-Frame-Options: DENY`, `Cache-Control: no-store`, `Content-Security-Policy: default-src 'none'`, and `Referrer-Policy: no-referrer`.
- The `auralis://` custom URL scheme only dispatches predefined in-app commands (transport, source switching, presets, timers, and window toggles), is rate-limited (`12 / 2s`), validates finite volume bounds (`0–100`), and does not execute arbitrary shell commands or file paths.

## WebView, IPC & File Validation Hardening

- **WebView (`WKWebView`)**: Script messages are accepted **only** from the main frame (`frameInfo.isMainFrame`) on allow-listed YouTube Music / Google OAuth origins; navigation and popups reject non-HTTP(S) schemes before loading or handing off to `NSWorkspace.shared.open`.
- **Update & Deep-Link URLs**: Release links from GitHub API are restricted to `https://github.com` and `https://*.githubusercontent.com`; Apple Music deep links accept only `https://` / `music://`; Spotify history replay requires strict `spotify:track:<alphanumeric>` URIs.
- **Discord IPC Socket**: Before connecting to `discord-ipc-0..9` (including `/tmp` fallback), Auralis verifies via `lstat` that the entry is a genuine Unix domain socket (`S_IFSOCK`), not a symlink, and owned by the current user (`getuid()`).
- **Bounded File Imports**: Backup JSON imports are capped at **25 MB** and Cloud Sync reads at **20 MB** (rejecting symlinks and non-regular files), with all numeric DSP/playback/UI values checked for `.isFinite` and clamped to safe ranges.
- **Keychain Migration**: Legacy plaintext tokens in `UserDefaults` are automatically migrated to **macOS Keychain** (`kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`) and scrubbed from the `.plist`.

---

## Local Data Storage & Backups

All personal data remains on your Mac:

- **Listening History**: `~/Library/Application Support/Auralis/listening-history-v1.json`
- **Local Lossless Library Index**: `~/Library/Application Support/Auralis/local-library.json` (metadata and file paths only — audio files remain in their original folders and are never copied or uploaded)
- **Song Moment Bookmarks**: `~/Library/Application Support/Auralis/bookmarks.json`
- **Per-Track Auto-Memory**: `~/Library/Application Support/Auralis/trackMemory.json`
- **Offline Lyrics Cache**: `~/Library/Caches/com.nonbytes.auralis/lyrics-cache-v1.json` (up to 500 tracks)
- **Preferences, PEQ Profiles & Device Bindings**: macOS `UserDefaults` (`~/Library/Preferences/com.nonbytes.auralis.plist`)
- **Cloud Sync (Optional)**: `auralis-sync-v1.json` inside your chosen iCloud Drive or sync folder (profiles, bindings, listening stats, track memories, bookmarks, custom ambient presets, and Night Mode state — **never** auth tokens or cookies)
- **YouTube Music Web Session**: Standard WebKit storage (`~/Library/WebKit/com.nonbytes.auralis`)
- **JSON Backup & Restore**: Exports PEQ profiles, bindings, shortcuts, settings, lyrics offsets, and listening history only — **never exports login cookies, passwords, or auth tokens**.
- **Secrets & Tokens**: ListenBrainz token, Last.fm API secret/session key, and the Local API Bearer token are stored in **macOS Keychain** (`com.nonbytes.auralis`, `kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly`) — legacy `UserDefaults` entries are migrated and removed automatically on launch.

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
