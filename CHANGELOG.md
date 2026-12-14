# Changelog

All notable changes to **MountWatch** are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

## [0.2.1] - 2026-12-14

### Changed
- Redesigned the macOS app icon (`AppIcon.icns`) around the crisp menu bar `externaldrive.badge.checkmark` symbol on a dark graphite squircle.
- Gated the inline `SMART` button to native S.M.A.R.T.-capable transports (Thunderbolt, USB4 tunnels, NVMe, PCIe, SATA, SAS, Apple Fabric, Fibre Channel) when `smartctl` is installed, keeping standard USB drive rows focused on `Open` and `Eject` while moving on-demand S.M.A.R.T. checks into the drive context menu.
- Clarified the unsupported S.M.A.R.T. message when macOS blocks SAT pass-through on USB enclosures.

### Fixed
- Fixed `lipo -verify_arch` argument order in the GitHub Actions CI workflow.

## [0.2.0] - 2026-12-14

### Added
- **Unified Hardware-to-Volume Routing Tree:** Visualizes Mac port → USB hub enclosure → USB 3 / USB 2.0 sub-controllers → physical disk → partition/volume leaves with color-coded Retina signal pipes and adaptive max-height scroll container.
- **USB Hub & Port Analysis:** Zero-sudo `IOKit`/`IOPort` hub topology mapping across paired USB 3 and USB 2.0 companion controllers, USB 3 capability tracking, cable bottleneck detection, **Port-Swap** / **Open High-Speed Port** optimization hints, and one-click plain-text hub report export.
- **Tiered Hub Power & Media Diagnostics:** Monitors upstream bus-power current budgets (`< 70%` healthy, `70–89%` or `>= 2` rotational / `>= 800 mA` drives caution, `>= 90%` or overcurrent overload), rotational vs. solid-state media (`Medium Type`), and live hardware bus fault counters.
- **Local Display Aliases:** Context-menu renaming for USB hubs and external drives stored locally while preserving OEM hardware names in exported diagnostic reports.
- **Advanced Settings Window (`⌘,`):** Dedicated 4-tab macOS Settings window (*General*, *Monitoring*, *Notifications*, *Drives & Tools*) with configurable poll intervals, stall/mount thresholds, menu bar readout modes, auto-open Finder, per-event notification toggles, `.dmg` & ignored-volume filters, learned ETA baseline management, custom `smartctl` path, and `history.json` export.
- **Learned Progress & Persistent History:** Saves per-volume check baselines in `~/Library/Application Support/MountWatch/history.json` to display progress and ETA on repeat checks.
- **USB Link & Power Diagnostics:** Reads negotiated USB speed (`5 Gbps`, `10 Gbps`, `480 Mbps` degraded warning, `USB4 Tunnel`) and bus current (`mA`) from `IOKit`.
- **On-Demand System Log Drawer:** Queries `diskarbitrationd` and kernel storage/USB logs for active and unmounted volumes.
- **Safe Eject + Blocker Detection:** One-click Eject with `lsof` blocker identification (`Reveal` app / `Retry`).
- **One-Click Read-Only Mount:** Runs `diskutil mount readOnly` directly on unmounted external partitions with active-`fsck` safety guardrails.
- **Unexpected Disconnect Alerts:** Monitors `NSWorkspace.willUnmountNotification` and notifies if a mounted external drive disconnects unexpectedly; flags non-journaled (`exFAT`/`MS-DOS`) drives.
- **Optional Deep S.M.A.R.T.:** Reads `smartctl` metrics (with `-d sat` fallback) when `smartmontools` is installed.
- **Custom App Icon & Release Packaging:** Generated `AppIcon.icns`, added `.symbolEffect(.pulse)` during active checks, added `make install`, Universal binary (`arm64` + `x86_64`) build support, `.dmg`/`.zip` release packager, and GitHub Actions CI/Release workflows under the MIT License (`io.github.popolque.MountWatch`).

### Fixed
- Filtered out non-mountable APFS physical stores, APFS container whole disks, virtual disk images, and `nobrowse` system mounts from external drive lists and `Recent Checks`.

## [0.1.0] - 2026-12-13

### Added
- Initial release of MountWatch menu bar app and `MountWatchCore`.
- Zero-sudo `fsck_*` process monitoring (`sysctl KERN_PROC_ALL` + `/bin/ps`), `DiskArbitration` volume tracking, `IOKit` throughput/error/retry counters, 60-second sparkline, `IOPMAssertion` sleep prevention, macOS notifications, Launch at Login, and Demo/Simulation Mode.
