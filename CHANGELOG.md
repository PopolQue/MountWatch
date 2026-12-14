# Changelog

All notable changes to **MountWatch** are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

### Added
- **Advanced Settings Window:** Added a dedicated 4-tab macOS Settings window (*General*, *Monitoring*, *Notifications*, *Drives & Tools*) with configurable poll intervals, stall/mount thresholds, menu bar readout modes, auto-open Finder, per-event notification toggles, `.dmg` & ignored-volume filters, learned ETA baseline management, custom `smartctl` path, and `history.json` export.

### Changed
- Prepared project for open-source release under the MIT License (`io.github.popolque.MountWatch`).
- Added Universal binary (`arm64` + `x86_64`) build support, `.dmg`/`.zip` release packager, and GitHub Actions CI/Release workflows.

## [0.2.0] - 2026-12-14

### Added
- **Learned Progress & Persistent History:** Saves per-volume check baselines in `~/Library/Application Support/MountWatch/history.json` to display progress and ETA on repeat checks.
- **USB Link & Power Diagnostics:** Reads negotiated USB speed (`5 Gbps`, `10 Gbps`, `480 Mbps` degraded warning, `USB4 Tunnel`) and bus current (`mA`) from `IOKit`.
- **On-Demand System Log Drawer:** Queries `diskarbitrationd` and kernel storage/USB logs for active and unmounted volumes.
- **Safe Eject + Blocker Detection:** One-click Eject with `lsof` blocker identification (`Reveal` app / `Retry`).
- **One-Click Read-Only Mount:** Runs `diskutil mount readOnly` directly on unmounted external partitions.
- **Unexpected Disconnect Alerts:** Monitors `NSWorkspace.willUnmountNotification` and notifies if a mounted external drive disconnects unexpectedly; flags non-journaled (`exFAT`/`MS-DOS`) drives.
- **Optional Deep S.M.A.R.T.:** Reads `smartctl` metrics (with `-d sat` fallback) when `smartmontools` is installed.
- **Custom App Icon & Menu Bar Pulse:** Generated `AppIcon.icns`, added `.symbolEffect(.pulse)` during active checks, and added `make install`.

## [0.1.0] - 2026-12-13

### Added
- Initial release of MountWatch menu bar app and `MountWatchCore`.
- Zero-sudo `fsck_*` process monitoring (`sysctl KERN_PROC_ALL` + `/bin/ps`), `DiskArbitration` volume tracking, `IOKit` throughput/error/retry counters, 60-second sparkline, `IOPMAssertion` sleep prevention, macOS notifications, Launch at Login, and Demo/Simulation Mode.
