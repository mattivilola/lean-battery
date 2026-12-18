# Contributing

Keep LeanBattery small, fast, and truly native to macOS. Start with a focused issue or PR; discuss substantial features before building them.

## Core Principles

1. **Zero idle CPU on AC power:** No timers when plugged in; wake only on `IOKit` or `ProcessInfo` notifications.
2. **Coarse coalesced polling on battery:** Never add 1-second loops, `powermetrics`, or privileged `root` helpers.
3. **Pure AppKit UI:** Keep `NSStatusItem` + `NSMenu` built lazily in `menuWillOpen`. No animations, `TimelineView`, or live sparklines.
4. **No external dependencies** beyond Sparkle 2 (for signed auto-updates).

## Local Setup

1. Install Xcode's Swift 6.0+ toolchain on macOS 14+.
2. Run `make test`.
3. Run `make run` to test your change in the local ad-hoc signed bundle.
4. Verify your change doesn't add idle CPU/wakeups using `top -l 2 -pid <PID> -s 2 -stats pid,command,cpu,mem,threads,idlew,power`.

No Apple signing certificate, notary profile, or Sparkle key is needed for local development builds.

## Pull Requests

- Keep `LeanBatteryCore` pure and testable where possible, with focused `XCTest` coverage in `Tests/LeanBatteryCoreTests/`.
- For new stale-helper presets or rules, prefer safe defaults (low CPU, minimum age, keep newest instances, never flag active shells or SSH tunnels).
- For UI changes, include a screenshot when useful.

Contributions are licensed under the project's [MIT license](LICENSE).
