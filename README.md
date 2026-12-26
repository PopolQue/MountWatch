# MountWatch

[![CI](https://github.com/PopolQue/MountWatch/actions/workflows/ci.yml/badge.svg)](https://github.com/PopolQue/MountWatch/actions/workflows/ci.yml)
[![Release](https://img.shields.io/github/v/release/PopolQue/MountWatch)](https://github.com/PopolQue/MountWatch/releases/latest)
[![macOS 15+](https://img.shields.io/badge/macOS-15.0%2B-blue)](https://www.apple.com/macos/)
[![Swift 6](https://img.shields.io/badge/Swift-6.0-orange)](https://swift.org)
[![License: MIT](https://img.shields.io/badge/License-MIT-green.svg)](LICENSE)

Zero-sudo macOS menu bar utility that surfaces silent background `fsck` repairs, IOKit storage errors, and USB hub bottlenecks before you unplug a drive mid-check.

![MountWatch menu bar popover showing active fsck hardware error telemetry alongside the USB hub routing tree](docs/screenshot.png)

---

## The Problem

When you plug an external drive (especially **exFAT**, **FAT32**, or **HFS+**) into a Mac after an improper eject, `diskarbitrationd` often launches a background `fsck_*` repair before mounting the volume. macOS displays no progress bar, no notification, and no status in Finder or Disk Utility—the drive's LED simply blinks while the volume remains invisible.

On a multi-terabyte spinning drive, that silent repair can take **15–60+ minutes**. Unplugging the drive to test another port interrupts the repair mid-pass and risks further filesystem corruption.

**MountWatch** surfaces these hidden pre-mount checks in your menu bar and separates a slow, healthy scan from a drive throwing hardware read errors or browning out on an underpowered USB hub.

---

## Features

### Pre-Mount `fsck` & Sleep Protection
- **Pre-Mount `fsck` & Repair-Trend Telemetry:** Detects active `fsck_exfat`, `fsck_msdos`, `fsck_apfs`, `fsck_hfs`, `fsck_udf`, `fsck_fskit`, and `fsck_cs` processes before volumes mount—showing live MB/s throughput, a 60-second sparkline, bytes scanned, elapsed time, and per-drive repair duration history that flags lengthening repairs (`↑ X.X×`).
- **Learned Per-Drive ETAs:** Persists historical scan throughput per volume in `~/Library/Application Support/MountWatch/history.json` to estimate remaining repair time.
- **Automatic Idle-Sleep Prevention:** Holds a scoped `IOPMAssertion` while an `fsck` pass is running so macOS does not sleep mid-repair.

### USB Hub & Drive Diagnostics
- **Unified Hub, Thunderbolt & PCIe Tree:** Pairs logical USB 3 and companion USB 2.0 controllers into one physical hub view, inspects Thunderbolt/USB4/PCIe lane speeds, and flags `480 Mbps` bottlenecks, port-swap opportunities, and drives running below their own historical peak speed.
- **Tiered Bus-Power Tracking:** Evaluates allocated current (`mA`) against the host port budget and flags multi-HDD spin-up / high-draw surge risk (`< 70%` healthy, `70–89%` or `>= 2` rotational / `>= 800 mA` drives caution, `>= 90%` or overcurrent overload) alongside live bus fault counters. Faults from before MountWatch was watching are shown as a note, not a warning.
- **Native IOKit S.M.A.R.T., IOKit Errors & Background Context:** Reads NVMe & ATA S.M.A.R.T. metrics (temperature, SSD life %, TBW, unsafe shutdowns, media/sector & UDMA CRC errors) directly via IOKit with zero `smartmontools` dependency, polls external drives and the internal Mac SSD in the background with overheat/wear alerts, tracks live IOKit read/write errors, and surfaces **Time Machine**, **Spotlight**, **Low Space**, and **Locked APFS** badges.
- **Drive Reliability Ledger:** Accumulates per-UUID behavioral history (dirty mounts, unexpected disconnects, lifetime IOKit errors/retries, peak link speed, repair duration trends, and up to 20 S.M.A.R.T. snapshots with temperature history) in `history.json` — giving meaningful drive health even on S.M.A.R.T.-blocked USB enclosures.

### Long-Term Drive Health
- **One Verdict per Drive:** `Healthy`, `Watch`, or `Replace soon`, always with the reasons. Combines S.M.A.R.T., recent I/O errors, disconnects, response times, repair trends, file checks, and drive tests, and points to the cable or hub when the drive is probably not at fault.
- **Years of History:** Daily temperature, SSD wear, used space, and response times are kept for up to five years and charted in **Settings → Drive Health**. Each drive's response time is compared with its own past, which works even when a USB enclosure hides S.M.A.R.T.
- **Forecasts:** Estimates when an SSD reaches its rated endurance and when a volume fills up, once there is enough steady history.
- **File Checks:** Reads your files, compares them with checksums stored on your Mac, and flags files whose contents changed although nothing modified them. Runs on demand or on a schedule, and never writes to the drive.
- **Drive Test:** Writes temporary files, reads them back, and deletes them. The quick test measures speed; the full test fills the free space to expose drives with fake capacity.
- **Backup Awareness:** When a drive has a problem, shows when Time Machine last ran and whether it covers that drive. Other backup tools are not detected.
- **Remote Alerts & Prometheus:** Optional alerts to ntfy, Slack, Discord, or your own webhook, and `mountwatch metrics` for Prometheus.

### Recovery & Customization
- **Eject Hub, `Eject All` & Open Files Lookup:** Safely eject an entire hub or all connected drives at once with a **Safe to unplug** confirmation, inspect open files proactively via `lsof`, or surface locking processes (`Reveal` / `Retry`) when an eject is blocked.
- **Zero-Sudo Sleep-Guard:** Optional pre-sleep `diskutil unmountDisk` (`All External Drives` or `Selected Drives Only`, skipping active `fsck` checks across both physical and APFS synthesized disks) with UUID-matched auto-remount on wake so unplugging while asleep never corrupts exFAT/HFS+ drives.
- **Guarded Mount, Read-Only & Encrypted APFS Unlock:** One-click `Mount`, `Mount Read-Only` (`diskutil mount readOnly`), and inline passphrase unlock (`diskutil apfs unlockVolume -stdinpassphrase`) for unmounted or encrypted volumes, blocked from running while an active `fsck` pass holds the device.
- **URL Scheme, Hotkey Recorder & Localization:** `mountwatch://` URL automation (eject links ask for confirmation), custom Carbon global shortcut recorder, actionable macOS notifications, one-click Markdown diagnostic reports, optional background GitHub Release update checks, English (default) and German UI with a language setting, and a 7-pane macOS Sequoia System Settings window (`General`, `Monitoring`, `Sleep-Guard`, `Drive Health`, `S.M.A.R.T. & Health`, `Notifications`, `Drives & Data`) with live search and full check history.

---

## Command-Line Interface (CLI)

`MountWatch.app` bundles `mountwatch-cli` (automatically symlinked as `mountwatch` on `PATH` when installed via Homebrew Cask):

```bash
mountwatch status [--json]                          # Active fsck checks and external volumes
mountwatch hubs [--json]                            # USB hub topology, power budgets, and hints
mountwatch ledger [--json]                          # Per-drive reliability & repair history
mountwatch smart [<disk>] [--smartctl <path>] [--json]
                                                    # Native IOKit (+ smartctl) S.M.A.R.T. health
mountwatch wait [--disk <name|bsd>] [--timeout <s>] [--interval <s>] [--wait-for-start] [--json]
                                                    # Wait for active fsck checks to finish
mountwatch eject <disk|name> [--json]               # Safely eject drive (fsck-guarded)
mountwatch eject-all [--json]                       # Safely eject all mounted external drives
mountwatch unmount <disk|name> [--json]             # Unmount volume (keep drive connected)
mountwatch mount <disk|name> [--read-only] [--json] # Mount volume (fsck-guarded)
mountwatch logs [<disk>] [--last <min>] [--json]    # Recent diskarbitrationd & kernel logs
mountwatch report [--output <path>]                 # Full Markdown diagnostic report
mountwatch health [--json]                          # One verdict per drive, with reasons and forecasts
mountwatch verify <disk|name> [--accept] [--json]   # Check files against stored checksums (exit 4: problem found)
mountwatch test <disk|name> [--full] [--json]       # Speed and data test (exit 4: problem found)
mountwatch metrics [--output <path>]                # Health metrics in Prometheus text format
```

`mountwatch test --full` fills the free space with temporary files. Back up first: on a drive with fake capacity, writing can overwrite existing files.

For source/DMG installs, run `make install-cli` or click **Install to /usr/local/bin** in **Settings → Drives & Data**.

---

## How It Works Without `sudo`

MountWatch relies exclusively on unprivileged macOS system APIs:

- **Kernel Process Table + `/bin/ps`:** Scans `sysctl KERN_PROC_ALL` in memory for near-zero idle CPU; `/bin/ps` is only spawned while an `fsck*` PID is active.
- **DiskArbitration (`DiskArbitration.framework`):** Subscribes to disk appearance, mount-approval, and state-change callbacks to catch volumes held in pre-mount repair.
- **IOKit (`IOKit.framework`):** Queries `IOBlockStorageDriver` statistics (bytes read/written, read/write errors, retries, media characteristics) and walks the `IOUSBHostDevice` / hub registry tree for link speeds, port topology, and `bMaxPower` allocations.
- **IOKit Power Management:** Creates `IOPMAssertionCreateWithName` (`PreventUserIdleSystemSleep`) assertions strictly scoped to active `fsck` runs.

```mermaid
flowchart LR
    K["sysctl KERN_PROC_ALL<br/>(zero-cost idle scan)"] -->|"fsck* PID found"| PS["/bin/ps (LC_ALL=C)<br/>target /dev/rdiskXsY"]
    DA["DiskArbitration<br/>(DASession callbacks)"] --> COORD["CheckCoordinator<br/>(MountWatchCore)"]
    IO["IOKit<br/>(IOBlockStorageDriver + USB Hub Tree)"] --> COORD
    PS --> COORD
    HIST["Local History JSON<br/>(Learned ETA)"] <--> COORD
    COORD --> SLEEP["IOPMAssertion<br/>(Prevent Idle Sleep)"]
    COORD --> UI["AppKit NSStatusItem + NSPopover<br/>& macOS Notifications"]
```

---

## Requirements

- **macOS 15.0 (Sequoia)** or later (Universal binary: Apple Silicon `arm64` + Intel `x86_64`)
- **Built-in S.M.A.R.T.:** Native IOKit NVMe & ATA S.M.A.R.T. works out of the box on Thunderbolt, USB4, PCIe, and SATA with zero extra packages
- **Optional:** `brew install smartmontools` for probing supported USB-to-NVMe/SATA bridges (`sat`, `sntjmicron`, `sntrealtek`, `sntasmedia`)

---

## Installation

### Option A: Homebrew

```bash
brew install --cask popolque/tap/mountwatch
```

*(On newer Homebrew versions, you may be prompted to trust the third-party tap first with `brew trust popolque/tap`. If macOS Gatekeeper blocks first launch, see the note below or pass `--no-quarantine`.)*

### Option B: Download Release (`.dmg` / `.zip`)

1. Download `MountWatch-<version>-universal.dmg` or `MountWatch-<version>-universal.zip` from [GitHub Releases](https://github.com/PopolQue/MountWatch/releases/latest).
2. Verify the download checksum:
   ```bash
   shasum -a 256 -c SHA256SUMS.txt
   ```
3. Move `MountWatch.app` to `/Applications`.

> **First-launch Gatekeeper note:** Release builds are ad-hoc signed rather than notarized with a paid Apple Developer ID. If macOS blocks first launch, click **Open Anyway** in **System Settings → Privacy & Security**, or remove the quarantine attribute in Terminal:
> ```bash
> xattr -dr com.apple.quarantine /Applications/MountWatch.app
> ```

### Option C: Build from Source

Requires **macOS 15.0+** and **Swift 6.0+** (Xcode or Command Line Tools):

```bash
git clone https://github.com/PopolQue/MountWatch.git
cd MountWatch
./scripts/build-app.sh
open dist/MountWatch.app
```

Or build and install directly into `/Applications`:

```bash
make install
open /Applications/MountWatch.app
```

### Uninstalling

If you enabled **Launch at Login**, turn it off in **Quick Settings** (or **System Settings → General → Login Items & Extensions**) before moving `MountWatch.app` to Trash.

---

## Safety & Scope

- **Offline & private:** Zero telemetry, analytics, or automatic network calls (only an explicit, user-clicked **Check for Updates** button queries GitHub Releases).
- **Read-only background monitoring:** DiskArbitration listeners, IOKit registry reads, and log tailing never modify disk state or request `sudo`.
- **Guarded user actions:** Safe eject (`diskutil unmountDisk` / `eject`) and read-only mount (`diskutil mount readOnly`) only run on explicit click and refuse to clash with an active `fsck` pass.
- **No `fsck` termination:** MountWatch never kills running `fsck_*` processes, as interrupting a repair pass can leave volume metadata inconsistent.

See [SECURITY.md](SECURITY.md) for the full privilege and safety model.

---

## Contributing & License

Contributions are welcome—see [CONTRIBUTING.md](CONTRIBUTING.md) and [CHANGELOG.md](CHANGELOG.md). Released under the [MIT License](LICENSE).
