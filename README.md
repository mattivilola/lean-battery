# LeanBattery

A tiny, open-source macOS menu bar guard that watches for runaway CPU processes, heavy apps left running on battery, and stale background helpers — **without draining your battery itself**.

Part of the **Lean** macOS app family (alongside [LeanTerm](https://github.com/mattivilola/lean-term) and [Lean Memo](https://github.com/mattivilola/lean-memo)).

## Why LeanBattery?

Many macOS performance monitors continuously spawn `powermetrics` as `root` or redraw animated SwiftUI views every frame — ironically burning 3–10% CPU while monitoring your battery.

LeanBattery is engineered to stay invisible:

- **0.0% CPU on AC power** — the timer is completely stopped while plugged in; it wakes only on `IOKit`'s plug/unplug notification.
- **No `sudo`, no `powermetrics`, no `ps`/`top` forks** — reads `IOKit` (`AppleSmartBattery`) and `libproc` (`proc_pidinfo`) directly in-process (~1–2 ms per scan).
- **Coarse coalesced polling on battery** — scans every 30s (or 60s / 120s) with 10s leeway so macOS runs it on efficiency cores.
- **Pure AppKit (`NSStatusItem` + `NSMenu`)** — zero SwiftUI `AttributeGraph`, zero `TimelineView`, zero animations. The menu is built only when you click it.
- **Zero background bloat** — pure Apple frameworks, MIT licensed (plus [Sparkle 2](release/SPARKLE-LICENSE.txt) for signed auto-updates).

## Features

- **Live battery snapshot:** charge %, live wattage (W), time remaining, Low Power Mode indicator, and battery health (cycle count & max capacity).
- **Sustained-CPU alerts:** only flags processes exceeding your CPU threshold (default `15%`) across multiple consecutive samples (default `3` samples) — ignores brief compilation or tab spikes.
- **Battery watchlist:** highlights heavy apps left open on battery (defaults: `Docker Desktop`, `GitKraken`, `Mac Performance Monitor`).
- **Stale helper cleanup:** detects orphaned `browser_crashpad_handler` processes and idle duplicate Codex/ChatGPT MCP `node` servers (always keeping the 2 newest, and never touching active `app-server`, `exec-server`, SSH proxies, or shell tasks).
- **Safe actions:** graceful `NSRunningApplication.terminate()` (`Cmd+Q`) for GUI apps; PID + start-time verified `SIGTERM` for stale helpers so recycled PIDs are never signaled.
- **Snooze & ignore:** snooze any flagged app for 1 hour or add it to your permanent allowlist.
- **Launch at Login:** native `SMAppService.mainApp` toggle.
- **Auto-updates:** signed Sparkle 2 updates (checks once every 24 hours + manual **Check for Updates…**).

## Install

Download the latest signed and notarized **`LeanBattery.dmg`** from [GitHub Releases](https://github.com/mattivilola/lean-battery/releases/latest), open it, and drag **LeanBattery** to **Applications**.

## Requirements

- macOS 14.0+ (Sonoma or newer)
- Swift 6.0+ (to build from source)

## Build & Run

```bash
make build    # Build local dev dist/LeanBattery.app (ad-hoc signed)
make run      # Build and launch local dev LeanBattery.app
make test     # Run LeanBatteryCore unit tests
make release  # Build, Developer ID sign, notarize, staple DMG/ZIP + appcast.xml
make publish  # Publish staged release to GitHub Releases
make install  # Copy notarized (or dev) LeanBattery.app into /Applications
make icon     # Regenerate branding/AppIcon.icns from branding/sources/app-icon-1024.png
```

## License

MIT — see [LICENSE](LICENSE).
