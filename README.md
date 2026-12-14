# MountWatch

[![CI](https://github.com/PopolQue/MountWatch/actions/workflows/ci.yml/badge.svg)](https://github.com/PopolQue/MountWatch/actions/workflows/ci.yml)
[![Release](https://img.shields.io/github/v/release/PopolQue/MountWatch)](https://github.com/PopolQue/MountWatch/releases/latest)
[![macOS 15+](https://img.shields.io/badge/macOS-15.0%2B-blue)](https://www.apple.com/macos/)
[![Swift 6](https://img.shields.io/badge/Swift-6.0-orange)](https://swift.org)
[![License: MIT](https://img.shields.io/badge/License-MIT-green.svg)](LICENSE)

Zero-sudo macOS menu bar utility for monitoring silent background `fsck` repairs, IOKit storage errors, and USB hub bottlenecks.

---

## The Problem

When you plug an external drive (especially **exFAT**, **FAT32**, or **HFS+**) into a Mac after an improper eject, `diskarbitrationd` often launches a background `fsck_*` repair before mounting the volume. macOS displays no progress bar, no notification, and no status in Finder or Disk Utility—the drive's LED simply blinks while the volume remains invisible.

On a large spinning hard drive, that pre-mount repair can take **15–60+ minutes**. Unplugging the drive to test another port interrupts the repair mid-pass and risks further filesystem corruption.

**MountWatch** surfaces these hidden pre-mount checks in your menu bar and distinguishes a slow, healthy scan from a drive throwing hardware read errors or browning out on an underpowered USB hub.

---

## Features

- **Pre-Mount `fsck` Visibility:** Detects active `fsck_exfat`, `fsck_msdos`, `fsck_apfs`, `fsck_hfs`, `fsck_udf`, `fsck_fskit`, and `fsck_cs` processes before volumes mount—displaying live MB/s throughput, a 60-second sparkline, bytes scanned, elapsed time, and learned per-drive ETAs (`~/Library/Application Support/MountWatch/history.json`).
- **Idle Sleep Prevention:** Automatically holds an IOKit power assertion (`IOPMAssertion`) while an active check runs so your Mac does not sleep mid-repair.
- **IOKit Error & S.M.A.R.T. Monitoring:** Reads per-device read/write errors, retry counters, media type (rotational vs. solid-state), and optional `smartctl` S.M.A.R.T. metrics (`brew install smartmontools`) with zero `sudo` (inline `SMART` is gated to native SMART-capable transports like Thunderbolt, USB4, NVMe, PCIe, and SATA, with right-click probing available for USB enclosures).
- **Unified Routing Tree & USB Hub Topology:** Maps physical hubs across their paired USB 3 and USB 2.0 companion controllers with color-coded signal pipes, alerting you when a USB 3 drive is throttled to `480 Mbps` behind a USB 2.0 port or when swapping two hub ports unlocks full speed.
- **Tiered Bus-Power Budget Tracking:** Calculates allocated current (`mA`) against the host port budget and flags multi-HDD spin-up / high-draw surge risk (`< 70%` healthy, `70–89%` or `>= 2` rotational / `>= 800 mA` drives caution, `>= 90%` or overcurrent overload) plus live hardware bus fault counters.
- **Local Display Aliases:** Rename USB hubs and external drives locally while preserving OEM hardware names in exported diagnostic reports.
- **Recovery & Inspection Actions:** One-click read-only mount (`diskutil mount readOnly`) with active-`fsck` safety guardrails, safe eject with `lsof` blocker lookup (`Reveal` / `Retry`), unexpected disconnect alerts, strict APFS container/physical store filtering, and on-demand `diskarbitrationd`/kernel log tailing.
- **4-Tab Advanced Settings (`⌘,`):** Configure poll intervals, stall/grace thresholds, menu bar readout mode (`Speed`, `ETA`, `Elapsed`, `Icon Only`), granular per-event notifications, `.dmg`/ignored-volume filters, learned ETA baselines, and `history.json` export.

---

## How It Works Without `sudo`

MountWatch relies exclusively on unprivileged macOS system interfaces:

- **Kernel Process Table + `/bin/ps`:** Scans `sysctl KERN_PROC_ALL` in memory for near-zero idle CPU; `/bin/ps` is only invoked while an `fsck*` process is active.
- **DiskArbitration (`DiskArbitration.framework`):** Subscribes to disk appearance, mount-approval, and state-change callbacks to catch volumes held in pre-mount repair.
- **IOKit (`IOKit.framework`):** Queries `IOBlockStorageDriver` statistics (bytes read/written, read/write errors, retries, media characteristics) and walks the `IOUSBHostDevice` / hub registry tree for negotiated link speeds, port topology, and `bMaxPower` allocations.
- **IOKit Power Management:** Creates `IOPMAssertionCreateWithName` (`PreventUserIdleSystemSleep`) assertions strictly scoped to active `fsck` runs.

```mermaid
flowchart LR
    K["sysctl KERN_PROC_ALL<br/>(zero-cost idle scan)"] -->|"fsck* PID found"| PS["/bin/ps (LC_ALL=C)<br/>target /dev/rdiskXsY"]
    DA["DiskArbitration<br/>(DASession callbacks)"] --> COORD["CheckCoordinator<br/>(MountWatchCore)"]
    IO["IOKit<br/>(IOBlockStorageDriver + USB Hub Tree)"] --> COORD
    PS --> COORD
    HIST["Local History JSON<br/>(Learned ETA)"] <--> COORD
    COORD --> SLEEP["IOPMAssertion<br/>(Prevent Idle Sleep)"]
    COORD --> UI["SwiftUI MenuBarExtra<br/>& macOS Notifications"]
```

---

## Requirements

- **macOS 15.0 (Sequoia)** or later
- **Apple Silicon** (`arm64`) or **Intel** (`x86_64`) — Universal binary

---

## Installation

### Option A: Download Release (`.dmg` / `.zip`)

1. Download `MountWatch-0.2.1-universal.dmg` or `MountWatch-0.2.1-universal.zip` from [GitHub Releases](https://github.com/PopolQue/MountWatch/releases/latest).
2. Verify the checksum against `SHA256SUMS.txt`:
   ```bash
   shasum -a 256 -c SHA256SUMS.txt
   ```
3. Move `MountWatch.app` to `/Applications`.

> **First-launch Gatekeeper note:** MountWatch is currently ad-hoc signed (not notarized with an Apple Developer ID certificate). If macOS warns that it cannot verify the developer, either click **Open Anyway** under **System Settings → Privacy & Security**, or clear the quarantine attribute in Terminal:
> ```bash
> xattr -dr com.apple.quarantine /Applications/MountWatch.app
> ```

### Option B: Build from Source

Requires **macOS 15.0+** and **Swift 6.0+** (Xcode or Apple Command Line Tools):

```bash
git clone https://github.com/PopolQue/MountWatch.git
cd MountWatch
./scripts/build-app.sh
open dist/MountWatch.app
```

Or install directly to `/Applications`:

```bash
make install
open /Applications/MountWatch.app
```

---

## Demo / Simulation Mode

You can preview every UI state and macOS notification without a dirty drive:

1. Click the **MountWatch** menu bar icon.
2. Open **Settings (`⌘,`) → General → Developer & Demo Mode** (or Option-click the top-right gear icon in the popover to jump straight to it).
3. Trigger **Healthy**, **Read Errors**, or **Stalled** scenarios, inspect the simulated **System Log**, and test **Mount**, **Unplug**, or **Fail Mount** outcomes.

---

## Safety & Scope

- **Zero network access, zero analytics, zero telemetry.**
- **Read-only background monitoring:** DiskArbitration listeners, IOKit registry reads, and log tailing are strictly read-only and never require `sudo`.
- **Explicit user-triggered actions:** Write-adjacent actions—safe eject (`diskutil unmountDisk` / `eject`) and read-only mount (`diskutil mount readOnly`)—only run on explicit user click and guard against clashing with an active `fsck` pass.
- **No `fsck` interruption:** MountWatch intentionally does not kill running `fsck_*` processes; interrupting a repair pass can leave volume metadata inconsistent.

See [SECURITY.md](SECURITY.md) for the full privilege and safety model.

---

## Contributing & License

- Contributions welcome! See [CONTRIBUTING.md](CONTRIBUTING.md) and [CHANGELOG.md](CHANGELOG.md).
- Released under the [MIT License](LICENSE).
