# Changelog

All notable changes to LeanBattery will be documented in this file.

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
