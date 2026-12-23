# Changelog

All notable changes to LeanBattery will be documented in this file.

## 0.3.1 - 2026-12-23

- **Fixed popover button clicks:** Fixed `PillButton` hit-testing and mouse event handling (`hitTest`, `mouseDown`/`mouseDragged`/`mouseUp`, `acceptsFirstMouse`) so clicking anywhere on **Clean**, **Clean All**, **Quit**, **Save Battery Now**, **Scan**, and footer buttons reliably triggers the action instead of being swallowed by child labels/icons.
- **Tactile & live visual feedback for every action:** Buttons now show pressed states and immediate in-place busy labels (`Cleaning…`, `Quitting…`, `Scanning…`, `Saving battery…`), paired with a pinned status banner above the footer showing live progress, completion counts & reclaimed memory (e.g. `Cleaned 13 stale helpers (~51 MB)`), or clear warnings if a process couldn't be stopped. Scroll position is preserved across live updates.
- **Verified stale-process cleanup & zombie filtering:** Cleanup now runs asynchronously off the main thread, verifies exit via PID + start-time checks (filtering zombie processes), escalates stubborn stale helpers from `SIGTERM` to `SIGKILL` after a brief grace period, and refreshes the popover immediately.
- **Smarter sleep-blocker actions:** System-owned sleep-blocker daemons (such as `runningboardd`) now offer **Snooze** instead of a non-functional **Quit** button, while user-owned CLI blockers (such as `caffeinate`) can be stopped directly.

## 0.3.0 - 2026-12-18

- **New battery-saver dark popover UI:** Pure AppKit `NSPopover` styled in warm near-black + amber phosphor CRT accents matching the LeanBattery app icon, featuring a 12-segment retro-modern battery bar, color-coded live wattage readout, inline app icons & mini CPU bars, one-click Quit/Clean pills, and a compact footer toolbar. Zero SwiftUI, zero animations — the entire view hierarchy is released when closed (`0.0%` idle CPU, `0` idle wakeups). Right-click the menu bar icon for quick Settings.
- **CLI mode:** Headless `LeanBattery --status [--json]` and `LeanBattery --clean [--dry-run] [--include-watchlist]` for scripts, Alfred, and Raycast (automatically linked as `leanbattery` when installed via Homebrew).
- **Watchlist app picker:** Add any app via **Settings → Watchlist → Add App…** (`NSOpenPanel`).
- **Universal binary (`arm64` + `x86_64`):** Now supports both Apple Silicon and Intel Macs (macOS 14.0+).
- **Homebrew Cask & release tooling:** Added `mattivilola/homebrew-tap` (`brew install --cask mattivilola/tap/leanbattery`), `make doctor` preflight check, `make cask`, and automated release notes from `CHANGELOG.md`.
- **Fixes:** Stopped attributing detached `git fsmonitor--daemon` processes inside `GitKraken.app` as a running GitKraken GUI app; fixed battery max-capacity health % reading on Apple Silicon (`BatteryData.NominalChargeCapacity / DesignCapacity`).

## 0.2.0 - 2026-12-18

- **One-click "Save Battery Now":** quits all watchlisted apps and cleans all stale helpers in one shot, then shows a before → after wattage summary (~12s later).
- **Duplicate container runtime warning:** detects when 2+ runtimes (Docker Desktop, OrbStack, Colima, Rancher Desktop, Podman Desktop) are running simultaneously.
- **Sleep-blocker detector:** reads `IOPMCopyAssertionsByProcess` (zero-sudo `IOKit`) to flag apps holding `PreventUserIdleSystemSleep` / `PreventUserIdleDisplaySleep` on battery.
- **High-brightness & thermal pressure nudges:** reads `AppleARMBacklight` (flags `≥ 350 nits` or `≥ 75%` with a 1-click shortcut to Displays Settings) and `ProcessInfo.thermalState` (event-driven, zero polling).
- **Broader stale-helper presets:** generalized orphaned crashpad & idle duplicate MCP detection across Codex/ChatGPT, Claude, Cursor, VS Code, and Antigravity; added idle forgotten dev server detection (Vite, Next.js, Webpack, Nuxt, Astro, Remix, Nodemon, `tsc --watch`, `2h+` at `< 0.5%` CPU).
- **Custom stale rules JSON:** optional `~/.config/leanbattery/rules.json` (cached by mtime; click **Settings → Edit Custom Rules JSON…** to create and open a template).
- **Menu bar display modes & watchlist management:** choose Icon only, Watts, Percent, or Both; add apps directly to the watchlist from *Top CPU Processes* or *Sustained High CPU*.
- **Backward-compatible settings migration** from v0.1.0.

## 0.1.0 - 2026-12-18

- Initial release.
- Event-driven macOS menu bar monitor (`NSStatusItem` + `NSMenu`, pure AppKit, zero SwiftUI/animations).
- Signed Sparkle 2 auto-updates (checks once every 24 hours + manual **Check for Updates…**).
- Sleeps at 0.0% CPU on AC power; polls with coalesced `DispatchSourceTimer` on battery (30s / 60s / 120s).
- In-process `IOKit` battery reader (charge %, live wattage, time remaining, cycle count, max capacity, Low Power Mode).
- In-process `libproc` per-process CPU delta and memory sampler (no `sudo`, no `powermetrics`, no `ps`/`top` forks).
- Sustained-high CPU alert detection (ignores brief spikes), battery-unfriendly app watchlist, snooze (1h), and permanent ignore list.
- Safe built-in stale process cleanup (orphaned ChatGPT/Codex crashpad handlers and idle duplicate MCP servers) with PID start-time verification.
- Optional Launch at Login (`SMAppService`) and unplug notification.
