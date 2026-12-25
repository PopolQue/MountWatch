# Security Policy

## Security & Privilege Model

MountWatch is intentionally designed to run as a standard unprivileged user without `sudo` or root helper daemons:

- **Process Discovery:** Uses `sysctl(CTL_KERN, KERN_PROC, KERN_PROC_ALL)` in memory when idle, and invokes macOS's built-in `/bin/ps` only when an `fsck*` PID is active.
- **Disk & Hardware Telemetry:** Reads read-only `DiskArbitration` metadata, `IOKit` driver/USB/PCIe/Thunderbolt statistics (`IOBlockStorageDriver`, `IOUSBHostDevice`, `IONVMeSMARTInterface`, `IOATASMARTInterface`), and optional `tmutil`/`mdutil`/Homebrew `smartctl` status.
- **Guarded Disk Actions:** User-initiated and CLI/URL actions are limited to safe eject (`NSWorkspace.unmountAndEjectDevice` / `diskutil eject`), unmount (`diskutil unmount` / Sleep-Guard `diskutil unmountDisk`), mount / read-only mount (`diskutil mount [readOnly]`), unlocking encrypted APFS volumes via stdin pipe (`diskutil apfs unlockVolume -stdinpassphrase` — passphrases are never passed as CLI arguments or logged), and inspecting open file handles (`lsof`). All mutating disk actions verify via `MountSafetyGuard` (including APFS physical-store mapping) that no active `fsck_*` process holds the device. MountWatch never terminates `fsck_*` processes or runs `diskutil repairDisk`.
- **Network & Telemetry:** MountWatch collects **zero telemetry** and makes **zero background network requests by default**. Only an explicit click on **Check for Updates…** or opt-in automatic update checking (at most once per 24 hours) queries the GitHub Releases API (`api.github.com/repos/PopolQue/MountWatch/releases/latest`). Opt-in **Remote Alerts** (off by default) send the drive's name, the problem, and the Mac's name to the one address you enter, over HTTPS or, on your local network only, HTTP. That address is stored in your login keychain.
- **Local Data:** Stored in `~/Library/Application Support/MountWatch/`: check history and drive ledgers (`history.json`), daily health readings (`metrics.sqlite`), and, for volumes you check, file paths, dates, sizes, and SHA-256 checksums (`integrity/`). File contents are never stored or sent. The databases are readable only by your user account.
- **File Checks & Drive Tests:** File checks only read. Drive tests write to a new hidden folder (`.MountWatchTest-…`) on the volume you choose and delete only their own files. On a drive that reports fake capacity, filling the free space can overwrite existing files, so the app asks first.
- **App Sandbox:** MountWatch is distributed unsandboxed so it can query `/bin/ps`, `/usr/bin/log`, `/usr/sbin/lsof`, `/usr/sbin/diskutil`, `/usr/bin/tmutil`, `/usr/bin/mdutil`, and optional Homebrew `smartctl`.

## Supported Versions

| Version | Supported |
| --- | --- |
| `0.4.x` | Yes |
| `< 0.4.0` | No |

## Reporting a Vulnerability

Please report security issues privately via [GitHub Security Advisories](https://github.com/PopolQue/MountWatch/security/advisories/new) rather than opening a public issue. We will respond as quickly as possible with a fix and disclosure timeline.
