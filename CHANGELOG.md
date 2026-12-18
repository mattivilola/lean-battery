# Changelog

All notable changes to LeanBattery will be documented in this file.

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
