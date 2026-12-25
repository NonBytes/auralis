# Localhost HTTP API & Automation

← Back to [README](../README.md) · See also: [Features](FEATURES.md) · [Keyboard Shortcuts](SHORTCUTS.md)

## Localhost HTTP API

Enable in **Settings → General → Local Remote API** (disabled by default; binds strictly to `127.0.0.1`, default port `26538`). Designed for Raycast, Apple Shortcuts, Stream Deck, and personal scripts.

### Authentication & Security

Every request requires your 256-bit **Bearer token** (shown in **Settings → General → Local Remote API**, with **Show/Hide**, **Copy Token**, and **Rotate** buttons):

```bash
curl -fsS -H "Authorization: Bearer <YOUR_TOKEN>" http://127.0.0.1:26538/api/status
```

You can also pass the token via `X-Auralis-Token: <YOUR_TOKEN>`.

Built-in protections:
- **Loopback-only binding (`127.0.0.1`)** — never exposed to LAN or internet
- **Constant-time Bearer token check** — token is never exported in backups or Cloud Sync
- **Anti-CSRF & DNS rebinding protection** — no `Access-Control-Allow-Origin`, rejects any `Origin` or cross-site `Sec-Fetch-Site` header, strict `Host` allow-list (`127.0.0.1` / `localhost` / `[::1]`)
- **Strict HTTP method enforcement** — `GET` for reads, `POST` for state-changing actions (`405` otherwise)
- **Request limits & timeouts** — `8 KB` header cap, `2 KB` URI cap, `3s` connection timeout, duplicate security-header rejection, finite number checks, and **`60 req / 10s`** sliding-window rate limit (`429`)

### Endpoints

| Endpoint | Description |
| --- | --- |
| `GET /api/status` | Full JSON status (track, source, DSP, PEQ, Spatial, timers) |
| `POST /api/play` \| `/api/pause` \| `/api/playpause` | Playback transport control |
| `POST /api/next` \| `/api/previous` \| `/api/like` \| `/api/mute` | Track navigation, like, and mute toggle |
| `POST /api/volume?value=0..100` | Set active source volume |
| `POST /api/source?app=youtubeMusic\|spotify\|appleMusic\|tidal\|localFiles` | Switch active music source |
| `POST /api/peq/toggle` \| `/api/peq/slot?slot=A\|B` | Toggle PEQ or switch comparison slot |
| `POST /api/peq/profile?name=<query>` \| `GET /api/profiles` | Activate or list PEQ profiles |
| `GET /api/peq/preamp` \| `POST /api/peq/preamp?value=-4.5\|auto=true` | Read preamp, set dB, or apply Auto-Preamp |
| `GET /api/peq/headroom` | Check `maxPeakDB`, `overshootDB`, and recommended preamp at live DAC rate |
| `GET /api/peq/solo` \| `POST /api/peq/solo?band=1\|clear=true` | Read, solo a 1-based band, or clear solo |
| `GET /api/peq/fir` \| `POST /api/peq/fir?enabled=true\|false&mix=0..1` | Read or control FIR convolution and Wet/Dry mix |
| `GET /api/peq/bindings` | List per-device and per-app PEQ bindings |
| `POST /api/spatial?mode=off\|studio\|cinema\|concert` | Set Binaural Spatial Audio mode |
| `POST /api/dsp/scope?mode=selectedApps\|systemWide` | Switch DSP audio routing scope |
| `GET /api/outputs` \| `POST /api/outputs?name=<query>` | List audio output devices or switch active output |
| `POST /api/nightmode?enabled=true\|false` | Toggle Late-Night Compressor |
| `GET /api/ambient` \| `POST /api/ambient?scene=focus-rain\|off=true` | List scenes, apply scene, or stop |
| `GET /api/mood` \| `POST /api/mood?name=coding\|late-night\|podcast\|cinema` | List or apply 1-click Mood Mode macro |
| `GET /api/duck` \| `POST /api/duck?enabled=true\|false` | Read duck state or duck to 15% / restore |
| `GET /api/focus` \| `POST /api/focus?action=start\|break\|cancel&minutes=25` | Read or control Pomodoro Focus timer |
| `POST /api/lyrics/desktop?enabled=true\|false` | Toggle Desktop Lyrics overlay |
| `GET /api/stats/summary` \| `/api/track/memory` | Monthly stats & active track memory |

## CLI Companion

A zero-dependency CLI wrapper is included at [`scripts/auralis-cli`](../scripts/auralis-cli). It reads your token from `AURALIS_TOKEN` or `~/.config/auralis/api-token` (`chmod 600`) and passes it via `curl -K -` stdin config so it never appears in process arguments:

```bash
export AURALIS_TOKEN="<YOUR_TOKEN>"
./scripts/auralis-cli status
./scripts/auralis-cli source local
./scripts/auralis-cli mood late-night
./scripts/auralis-cli duck
./scripts/auralis-cli focus start 25
```

## Custom URL Scheme (`auralis://`) & Raycast

Control Auralis from Raycast, Apple Shortcuts, Notion, Obsidian, or Terminal **without enabling the HTTP API**:

| Category | URL Route | Notes / Aliases |
| --- | --- | --- |
| Playback | `auralis://play`, `pause`, `playpause`, `next`, `previous` | Aliases: `toggle`, `prev` |
| Volume & Duck | `auralis://volume/60`, `auralis://duck`, `auralis://duck/on\|off` | Also accepts `?value=` / `?enabled=`; alias `vol` |
| Source | `auralis://source/<name>` | `youtube` (`yt`/`ytm`), `spotify`, `apple` (`music`), `tidal`, `local` (`files`/`lossless`); alias `app` |
| Mood & Ambient | `auralis://mood/<name>`, `auralis://ambient/<scene>` | e.g. `mood/coding`, `ambient/focus-rain`, `ambient?off=true` |
| Night Mode | `auralis://nightmode`, `auralis://nightmode/on\|off` | Alias: `night` |
| PEQ | `auralis://peq/toggle`, `auralis://peq/profile?name=HD%20800` | Alias: `eq` |
| Focus Timer | `auralis://focus/start?minutes=25`, `auralis://focus/stop` | `1–180` minutes; alias `cancel` |
| Views | `auralis://lyrics`, `desktop-lyrics`, `stats`, `show` | `library/memories`, `library/bookmarks`, `library/moods` |

Ready-to-use Raycast Script Commands live in [`extras/raycast/`](../extras/raycast/README.md).
