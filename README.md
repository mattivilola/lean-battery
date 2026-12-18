<p align="center">
  <img src="branding/sources/app-icon-1024.png" width="128" height="128" alt="LeanBattery icon" />
</p>

<h1 align="center">LeanBattery</h1>

<p align="center">
  A tiny, free, open-source macOS menu bar guard that catches runaway CPU processes, duplicate container runtimes, sleep blockers, and stale background helpers — <strong>without draining your battery itself</strong>.
</p>

<p align="center">
  <a href="https://github.com/mattivilola/lean-battery/releases/latest"><strong>Download Latest (.dmg)</strong></a>
  ·
  <a href="CHANGELOG.md">Changelog</a>
  ·
  <a href="LICENSE">MIT License</a>
</p>

Part of the **Lean** macOS app family (alongside [LeanTerm](https://github.com/mattivilola/lean-term) and [Lean Memo](https://github.com/mattivilola/lean-memo)).

## Why LeanBattery?

Many macOS performance monitors continuously spawn `powermetrics` as `root` or redraw animated SwiftUI views every frame — ironically burning 3–10% CPU while monitoring your battery.

LeanBattery is engineered to stay invisible:

- **0.0% CPU on AC power** — the timer is completely stopped while plugged in; it wakes only on `IOKit`'s plug/unplug notification.
- **No `sudo`, no `powermetrics`, no `ps`/`top` forks** — reads `IOKit` (`AppleSmartBattery`, `AppleARMBacklight`, `IOPMCopyAssertionsByProcess`) and `libproc` (`proc_pidinfo`) directly in-process (~1–2 ms per scan).
- **Coarse coalesced polling on battery** — scans every 30s (or 60s / 120s) with generous leeway so macOS runs it on efficiency cores.
- **Pure AppKit (`NSStatusItem` + `NSMenu`)** — zero SwiftUI `AttributeGraph`, zero `TimelineView`, zero animations. The menu is built only when you click it.
- **Zero telemetry, no accounts, MIT licensed** — pure Apple frameworks plus [Sparkle 2](release/SPARKLE-LICENSE.txt) for signed auto-updates.

## Features

- **Live battery snapshot:** charge %, live wattage (W), time remaining, Low Power Mode indicator, and battery health (cycle count & max capacity). Choose your menu bar style: icon-only, watts (`12W`), percent (`80%`), or both.
- **One-click "Save Battery Now":** quits all watchlisted apps and cleans all stale helpers in one shot, then shows a before → after wattage summary (~12s later).
- **Sustained-CPU alerts:** only flags processes exceeding your CPU threshold (default `15%`) across multiple consecutive samples (default `3`) — ignores brief compilation or tab spikes.
- **Battery watchlist:** highlights heavy apps left open on battery (defaults: `Docker Desktop`, `GitKraken`, `Mac Performance Monitor`). Add any app directly from *Top CPU Processes* or remove it in *Settings → Watchlist*.
- **Duplicate container runtime warning:** flags when 2+ runtimes (Docker Desktop, OrbStack, Colima, Rancher Desktop, Podman Desktop) are running simultaneously.
- **Sleep-blocker detector:** flags apps holding `PreventUserIdleSystemSleep` or `PreventUserIdleDisplaySleep` on battery (filtering out `powerd`'s normal display-on assertion).
- **Brightness & thermal nudges:** warns when display brightness is high (`≥ 350 nits` or `≥ 75%`) with a 1-click shortcut to Displays Settings, and observes macOS `thermalState` (event-driven, zero polling).
- **Stale helper presets (toggleable):**
  - **AI coding tools:** orphaned `crashpad_handler` processes (`ppid == 1`) and idle duplicate MCP `node` servers (`> 2h` old, `< 0.5%` CPU) for Codex/ChatGPT, Claude, Cursor, VS Code, and Antigravity — always keeping the 2 newest instances per server and never touching active `app-server`, `exec-server`, SSH proxies, or shell jobs.
  - **Forgotten dev servers:** idle Vite, Next.js, Webpack, Nuxt, Astro, Remix, Nodemon, and `tsc --watch` processes running `2h+` at `< 0.5%` CPU.
  - **Custom JSON rules:** click **Settings → Edit Custom Rules JSON…** to add your own rules in `~/.config/leanbattery/rules.json`.
- **Safe actions:** graceful `NSRunningApplication.terminate()` (`Cmd+Q`) for GUI apps; PID + start-time verified `SIGTERM` for stale helpers so recycled PIDs are never signaled.
- **Snooze & ignore:** snooze any flagged app for 1 hour or add it to your permanent allowlist.
- **Launch at Login & Auto-updates:** native `SMAppService.mainApp` toggle and signed Sparkle 2 updates (checks once every 24 hours + manual **Check for Updates…**).

## Install

Download the latest signed and notarized **`LeanBattery.dmg`** from [GitHub Releases](https://github.com/mattivilola/lean-battery/releases/latest), open it, and drag **LeanBattery** into **Applications**.

## Requirements

- macOS 14.0+ (Sonoma or newer, Apple Silicon)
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
