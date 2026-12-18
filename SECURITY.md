# Security

LeanBattery is open-source software. Security fixes target the current `main` branch and are shipped via signed, Apple-notarized releases and Sparkle 2 auto-updates.

## Reporting a Vulnerability

Report vulnerabilities privately through GitHub's **Security → Report a vulnerability** page:
https://github.com/mattivilola/lean-battery/security/advisories/new

Please include the affected version or commit SHA, reproduction steps, and impact. Omit personal credentials or sensitive command-line output.

## Security Model

- **No root privileges:** LeanBattery runs strictly as the current user and only inspects/terminates processes owned by that user.
- **PID-reuse protection:** Before sending `SIGTERM` to a stale helper, LeanBattery re-verifies the target PID's `pbi_start_tvsec` against the sampled start time.
- **No telemetry or network listeners:** The only outbound network request is Sparkle 2 checking the HTTPS `appcast.xml` feed (once every 24 hours, or when you click *Check for Updates…*), verified against the pinned EdDSA public key in `Info.plist`.
