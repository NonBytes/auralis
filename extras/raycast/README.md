# Auralis Raycast Script Commands

Zero-dependency Raycast Script Commands powered by the built-in `auralis://` URL scheme (no HTTP API setup needed).

## Setup

1. Open **Raycast → Settings → Extensions → Script Commands → Add Script Directory**.
2. Select this `extras/raycast` folder.
3. Run any **Auralis** command straight from Raycast (you can also bind hotkeys to them inside Raycast).

## Included Scripts

| Script | Action |
| --- | --- |
| `auralis-toggle-play.sh` | Play / Pause active source |
| `auralis-duck.sh` | Duck volume to 15% / restore |
| `auralis-mood-coding.sh` | Apply **Coding** mood macro |
| `auralis-mood-late-night.sh` | Apply **Late Night** mood macro |
| `auralis-focus-25.sh` | Start 25-minute Pomodoro Focus session |
| `auralis-stats.sh` | Open Listening Stats window |

> For full JSON status / advanced scripting, enable **Localhost HTTP API** in Auralis Settings and use [`scripts/auralis-cli`](../../scripts/auralis-cli).
