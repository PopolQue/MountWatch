# Changelog

All notable changes to **MountWatch** are documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.1.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

## [0.5.0] - 2026-12-25

### Added
- **Drive Verdicts:** One verdict per drive (`Healthy`, `Watch`, `Replace soon`) with reasons, in the popover, the menu bar icon, the new **Settings → Drive Health** pane, and `mountwatch health`.
- **Long-Term History & Forecasts:** Keeps daily temperature, wear, used space, and response times for up to five years, warns when a drive becomes much slower than its own past, and estimates SSD end of life and disk-full dates.
- **File Checks:** On-demand or scheduled checksum checks (`mountwatch verify`) that find silently corrupted and unreadable files.
- **Drive Test:** Speed and data test with an optional full-capacity mode that exposes fake drives (`mountwatch test`).
- **Backup Awareness:** Problems are shown together with Time Machine's last run and whether it covers the drive.
- **Remote Alerts & Prometheus:** Optional alerts through ntfy, Slack, Discord, or a webhook, and `mountwatch metrics`.
- **German & Language Setting:** The whole app is available in German. English is the default, and **Settings → General → Language** switches to German or the system language after a restart. The command-line tool, copied diagnostic reports, and Shortcuts actions stay in English.
- **Idle Health Escalation & APFS Physical-Store Safety:** Menu bar icon and popover status dot now reflect idle critical/caution hardware I/O errors, S.M.A.R.T. warnings/failures, and USB hub faults (`AppHealthSummary`), and `IOKitAPFSPhysicalStoreResolver` maps synthesized APFS containers (`disk6`) back to their physical backing store (`disk5`) for `MountSafetyGuard` and `SleepGuardPlanner`.
- **Encrypted APFS Unlock & Tree/List Parity:** Added inline passphrase unlock (`diskutil apfs unlockVolume -stdinpassphrase`) for locked APFS volumes, `Log` / `Disk Utility` / `Check S.M.A.R.T.` parity in the topology tree, and a Sleep-Guard quick selector in **Quick Settings**.
- **S.M.A.R.T. Snapshot History & Internal SSD Polling:** Added S.M.A.R.T. temperature/wear history drawers in both the popover and **Settings → S.M.A.R.T. & Health**, background polling for unmounted external drives and the internal Mac SSD, and recursive rotational HDD detection for drives nested under USB hubs.
- **Full Check History, Custom Hotkey Recorder & Onboarding:** Added expandable/searchable check history in **Settings → Drives & Data** and the popover, a custom Carbon shortcut recorder with collision feedback, and a first-launch welcome card.
- **Actionable Notifications & `mountwatch://` URLs:** Added interactive notification actions (`Inspect Logs`, `Copy Diagnostics`, `S.M.A.R.T. Settings`, `Sleep-Guard Settings`) and `mountwatch://` deep links (`eject` and `eject-all` links ask for confirmation).
- **Optional Background Update Checks:** Added opt-in (off by default) 24h GitHub Release update checks with direct DMG/ZIP download links.
- **Expanded `mountwatch-cli` & PATH Installer:** Added guarded `eject`, `eject-all`, `unmount`, `mount [--read-only]`, `logs`, and `report` subcommands, `--smartctl` / `--wait-for-start` / `--interval` / `--json` options, `make install-cli`, and a one-click PATH installer in Settings.
- **CI & Release Automation:** Added `plutil -lint` and CLI smoke tests in `ci.yml`, plus optional secret-gated Developer ID notarization and `PopolQue/homebrew-tap` cask bump jobs in `release.yml`.

### Changed
- **Drive badges:** The popover now shows the verdict instead of a badge based on lifetime counters, so errors and disconnects older than 30 days no longer mark a drive. The lifetime counters are still in the drive's details. Error, disconnect, and response-time history starts with this version.

### Fixed
- **`mountwatch wait` outcome:** Waits until a finished check's volume has mounted or failed to mount before exiting, instead of reporting success as soon as `fsck` exits. Checks on an APFS physical store now count as mounted when one of its volumes mounts.
- **USB hub fault warnings:** Only faults that happen while MountWatch is watching cause a warning, until 24 hours pass without a new one. Older totals, which macOS keeps until the Mac restarts, are shown as a note. An overcurrent is reported once instead of twice.
- **USB 2 label:** Drives connected at USB 2 speed are no longer labelled `USB 3 (480 Mbps)`, or listed under a `USB 3 Root` heading in the tree view.
- **Settings layout:** The sidebar no longer cuts off pane names, and the custom name fields show their hint inside the field.
- **Quitting during a drive test:** The test files are deleted before the app quits.
- **Hanging system commands:** Calls to tools such as `diskutil` and `smartctl` could hang forever, ignoring their timeout, when many ran at once on a Mac with few cores.
- **Temperature warnings:** The menu bar, badges, and CLI use your configured NVMe/HDD limits instead of a fixed 65 °C.

## [0.4.1] - 2026-12-17

### Changed
- **Normalized Repair Slowdown Trends:** `fsck` slowdown detection now compares repairs by bytes scanned (`s/GB`, using a rolling median baseline) instead of raw duration, falling back to per-used-GB normalization when volume usage is available. Prevents larger metadata scans or fuller volumes from falsely flagging read-speed degradation.

## [0.4.0] - 2026-12-16

### Added
- **Native Zero-Dependency IOKit S.M.A.R.T. Reader:** Added `MountWatchIOKitSmart` C bridge (`IONVMeSMARTInterface` + `IOATASMARTInterface`) and pure-Swift binary parsers (`IOKitSmartReader`) so Thunderbolt, USB4, PCIe NVMe, and native SATA drives report S.M.A.R.T. health out of the box with zero `sudo` and zero `smartmontools` dependency.
- **DriveDx-Grade Health Metrics & Background Alerts:** Extracts SSD wear (`% used` / life remaining), available spare %, lifetime TBW, unsafe shutdowns, media/sector errors, UDMA CRC cable errors (`ATA ID 199`), and critical warning flags; adds 30-minute background polling for native-capable drives, clickable inline temperature pills (`40°C`), an upgraded popover inspector grid, and proactive overheat/wear/error alerts.
- **Per-Drive `fsck` Repair History & Slowdown Detection:** Tracks up to 20 chronological `fsck` durations and throughput samples per drive (with `v0.3` JSON backfill), flags lengthening repair trends (`↑ X.X×`) while separating true read-speed drops from larger metadata scans, and renders repair mini-bars in the popover + expandable history in Settings.
- **Thunderbolt / USB4 / PCIe Inspection & Peak-Speed Downgrades:** Detects PCIe Gen/lane speeds, USB4 tunnels, and negotiated Thunderbolt speeds alongside peak-speed downgrade warnings, volume free-space / `[LOW]` badges, and background work context (**Time Machine**, **Spotlight** indexing, **Encrypted Locked** APFS).
- **Bundled `mountwatch-cli`, Global Hotkeys & Diagnostics:** Added `mountwatch-cli` (`status`, `hubs`, `ledger`, `smart`, `wait`, all with `--json`), Carbon global shortcuts (no Accessibility permissions needed), one-click Markdown diagnostic reports, and manual GitHub Release update checks.

### Changed
- **macOS Sequoia System Settings Redesign (`⌘,`):** Upgraded Settings into a resizable `NavigationSplitView` window with a translucent sidebar, live settings search, colored squircle icon tiles across 6 focused panes (`General`, `Monitoring`, `Sleep-Guard`, `S.M.A.R.T. & Health`, `Notifications`, `Drives & Data`), and a read-only **Internal Mac SSD** inspect card.
- Expanded `smartctl` USB-bridge fallback probing to include `-d sat`, `-d sntjmicron`, `-d sntrealtek`, and `-d sntasmedia` with a 6s per-probe timeout.

## [0.3.0] - 2026-12-15

### Added
- **Hub-Level `Eject Hub` & `Eject All` ("Safe to Unplug"):** Atomic whole-disk and hub-wide safe eject with live `fsck` safety guards, per-volume `lsof` blocker attribution, right-click menu bar quick eject, and an auto-dismissing green **Safe to unplug** confirmation banner.
- **Zero-Sudo Sleep-Guard (`Unmount on Sleep` & `Auto-Remount on Wake`):** Opt-in `IORegisterForSystemPower` hook that cleanly unmounts eligible external drives before macOS sleeps (preventing improper-eject corruption when unplugging asleep) and automatically remounts still-attached drives by `volumeUUID` on wake with retry backoff.
- **Live Mounted-Drive Activity & Error Alerts:** Tracks live `IOBlockStorageDriver` throughput pills (`↑ / ↓ MB/s`) while the popover is open, fires deduplicated macOS alerts if hardware read/write errors climb mid-session, and adds proactive right-click **Inspect Open Files…** (`lsof`).
- **Drive Reliability Ledger ("Drive Passport"):** Extends `history.json` with backwards-compatible per-drive behavioral ledgers tracking dirty mounts, unexpected disconnects, failed mounts, lifetime IOKit errors/retries, peak negotiated link speed, and S.M.A.R.T. snapshots — surfaced via quiet `.watch` / `.atRisk` pills, inline **Drive Health History** drawers, and **Settings → Drives & Tools**.
- **Graphical Launch & Optional Dock Icon:** Opening `MountWatch.app` interactively from Finder, Spotlight, Launchpad, or Dock automatically opens the popover (keeping Login Item launches silent in the menu bar), alongside a **Show icon in Dock** toggle (in both **Quick Settings** and **Settings → General**) and a native Dock menu.

### Fixed
- Credited initial I/O errors on newly plugged-in drives after launch without re-crediting stale pre-launch kernel counters.
- Enforced a bounded Sleep-Guard pre-sleep budget (`<= 7s` inside the 8s `IOAllowPowerChange` cap), per-partition `diskutil unmount` for partial multi-volume `.selectedDrives` selection, and safe serial-queue drain on `SystemSleepGuardMonitor.stop()`.

## [0.2.4] - 2026-12-15

### Fixed
- Detached `standardInput` (`FileHandle.nullDevice`) in `SubprocessRunner` so child utilities (`diskutil`, `smartctl`, `lsof`, `ps`, `log`) can never hang waiting on stdin.
- Replaced cross-thread `Process.isRunning` / `Process.terminate()` timer calls in `SubprocessRunner` with lock-guarded `TimeoutState` + `terminationHandler` and POSIX `SIGTERM`/`SIGKILL` signaling.
- Routed `NSWorkspace.shared.unmountAndEjectDevice(at:)` in `DiskActionService.ejectVolume(at:)` onto `@MainActor` while keeping `lsof` blocker lookup off the main thread.

### Changed
- Removed the last remaining nil-guarded force-unwrap in `StorageTopologyTreeView` so the entire codebase has zero force-unwraps (`!`), `try!`, `as!`, or `fatalError`.

## [0.2.3] - 2026-12-15

### Changed
- Clarified S.M.A.R.T. banner states so unsupported USB enclosures explicitly report "not available through this enclosure" and partial S.M.A.R.T. reports without pass/fail use a neutral indicator.

### Fixed
- Fixed an IOKit `io_object_t` double-release in `IOKitDiskStatsReader` when a media node has no `IOBlockStorageDriver` parent (e.g., virtual disk images).
- Fixed `diskarbitrationd` detection in `SystemProcessScanner` (handling Darwin's 16-char `MAXCOMLEN` `p_comm` truncation and confirming via `proc_name`) so system-triggered `fsck` checks report accurately.
- Added `SubprocessRunner` with concurrent stdout/stderr draining and timeouts across `ps`, `smartctl`, `diskutil`, `lsof`, and `log show` to prevent 64 KB pipe deadlocks or hung USB bridge queries.
- Set `fetch-depth: 0` in CI and Release workflows so `CFBundleVersion` increments monotonically, and declared `NSPrivacyAccessedAPICategoryDiskSpace` (`E174.1`) in `PrivacyInfo.xcprivacy`.
- Moved `CheckCoordinator.tick()` off the main actor, enabled `applicationSupportsSecureRestorableState`, added right-click status bar menu + multi-display popover height, persisted Settings window frame, refreshed Launch-at-Login status on open, and replaced deprecated `NSApp.activate(ignoringOtherApps:)`.

## [0.2.2] - 2026-12-14

### Added
- Added `PrivacyInfo.xcprivacy` (declaring `UserDefaults` API usage), `MountWatch.entitlements`, and optional `NOTARY_PROFILE` notarization/stapling hooks in `scripts/package-release.sh`.
- Added structured `os.Logger` (`io.github.popolque.MountWatch`) diagnostics across persistence, disk actions, notifications, and app lifecycle.
- Added live macOS notification permission status, one-click **Allow Notifications**, and a **System Settings** deep-link in **Settings → Notifications**.
- Added `NSWorkspace.didWakeNotification` refresh so drives plugged/unplugged across sleep update immediately.
- Enforced single-instance launch (`LSMultipleInstancesProhibited` + runtime duplicate guard), added a standard AppKit `NSApp.mainMenu` (`⌘,`, `⌘Q`, Edit `⌘C/V/A`, Window `⌘W/M`), and added VoiceOver accessibility labels for the status bar item and icon-only buttons.
- Added one-click **Mount** (`diskutil mount`, guarded against active `fsck`) for unmounted-but-connected external partitions and **Unmount (Keep Connected)** in the drive context menu.

### Changed
- Redesigned Advanced Settings (`⌘,`) into a macOS Sequoia two-pane sidebar (`General`, `Monitoring`, `Notifications`, `Drives & Tools`).
- Deferred notification permission prompts until in-context use and grouped check alerts by partition ID so start → finish banners replace cleanly.
- Bumped default idle poll interval from `3s` to `5s`, dropped `--deep` from `codesign`, derived `CFBundleVersion` dynamically, and set `LSApplicationCategoryType`.
- Translated opaque macOS eject errors (such as `OSStatus error -47` / busy volume) into clear, actionable guidance.

### Fixed
- Replaced `MenuBarExtra(.window)` with a native AppKit `NSStatusItem` + `NSPopover` controller and `CappedScrollHeightLayout`, eliminating the macOS 15 collapse flicker while keeping compact height.

### Removed
- Removed Demo / Simulation Mode so MountWatch exclusively displays live macOS and IOKit hardware telemetry.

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
