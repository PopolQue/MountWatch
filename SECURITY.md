# Security Policy

## Security & Privilege Model

MountWatch is intentionally designed to run as a standard unprivileged user without `sudo` or root helper daemons:

- **Process Discovery:** Uses `sysctl(CTL_KERN, KERN_PROC, KERN_PROC_ALL)` in memory when idle, and invokes macOS's built-in `/bin/ps` only when an `fsck*` PID is active.
- **Disk & Hardware Telemetry:** Reads read-only `DiskArbitration` metadata and `IOKit` driver statistics (`IOBlockStorageDriver`, `IOUSBHostDevice`).
- **Disk Actions:** User-initiated actions are strictly limited to safe eject (`NSWorkspace.unmountAndEjectDevice`), read-only mounting (`diskutil mount readOnly`), and inspecting open file handles (`lsof`). MountWatch never invokes destructive write or repair tools.
- **Network & Telemetry:** MountWatch makes **zero network requests** and collects **zero telemetry**. Check history is stored locally in `~/Library/Application Support/MountWatch/history.json`.
- **App Sandbox:** MountWatch is distributed unsandboxed so it can query `/bin/ps`, `/usr/bin/log`, `/usr/sbin/lsof`, `/usr/sbin/diskutil`, and optional Homebrew `smartctl`.

## Supported Versions

| Version | Supported |
| --- | --- |
| `0.4.x` | Yes |
| `< 0.4.0` | No |

## Reporting a Vulnerability

Please report security issues privately via [GitHub Security Advisories](https://github.com/PopolQue/MountWatch/security/advisories/new) rather than opening a public issue. We will respond as quickly as possible with a fix and disclosure timeline.
