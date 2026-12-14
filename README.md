# MountWatch

[![CI](https://github.com/PopolQue/MountWatch/actions/workflows/ci.yml/badge.svg)](https://github.com/PopolQue/MountWatch/actions/workflows/ci.yml)
[![Release](https://img.shields.io/github/v/release/PopolQue/MountWatch)](https://github.com/PopolQue/MountWatch/releases/latest)
[![macOS 15+](https://img.shields.io/badge/macOS-15.0%2B-blue)](https://www.apple.com/macos/)
[![Swift 6](https://img.shields.io/badge/Swift-6.0-orange)](https://swift.org)
[![License: MIT](https://img.shields.io/badge/License-MIT-green.svg)](LICENSE)

**MountWatch** is a lightweight, zero-sudo macOS menu bar utility that surfaces live visibility into silent background `fsck_*` filesystem checks before macOS mounts your external drives.

---

## Why MountWatch Exists

When an external drive—especially a large **exFAT** or **FAT32** disk—is unplugged without ejecting cleanly, macOS `diskarbitrationd` automatically launches `fsck_exfat -y /dev/rdiskXsY` in the background before mounting the volume.

On a full spinning hard drive, that pre-mount repair can take **15–60+ minutes** while macOS shows **zero UI feedback**:
- **Finder** shows nothing.
- **Disk Utility** can hang on *"Loading disks…"* or show the volume greyed out.
- **Third-party drive apps** often report *"Unreadable Volumes"*.

Users frequently assume the drive is dead and unplug it mid-repair—restarting the scan from scratch or risking real filesystem corruption. **MountWatch** watches macOS's background checks in real time so you know the drive is actively being checked, whether it's healthy, and when it mounts.

---

## Features

- **Zero-Sudo `fsck_*` Detection:** Monitors `fsck_exfat`, `fsck_msdos`, `fsck_apfs`, `fsck_hfs`, `fsck_udf`, `fsck_fskit`, and `fsck_cs` with near-zero idle CPU (`sysctl KERN_PROC_ALL`).
- **Live Throughput & Health:** Shows read/write MB/s, a 60-second sparkline, bytes scanned, elapsed time, and `IOKit` read/write error & retry counters.
- **Learned ETA & Persistent History:** Saves per-volume check baselines locally (`~/Library/Application Support/MountWatch/history.json`) to show progress and estimated time remaining on repeat checks.
- **USB Link & Power Diagnostics:** Displays negotiated USB speed (`5 Gbps`, `10 Gbps`, `USB4 Tunnel`) and bus current (`mA`), flagging degraded `480 Mbps` USB 2.0 links in amber.
- **USB Hub & Port Analysis:** Maps external drives behind USB hubs and USB-C multiport dongles via `IOKit`/`IOPort` (zero `sudo`), showing USB-C PD vs. bus-powered status, total port current draw, live hardware bus fault counters (overcurrent, link errors, enumeration failures), USB 2.0 hub bottlenecks, and shared-hub repair warnings.
- **On-Demand System Log Tail:** Inspect `diskarbitrationd` and kernel storage/USB events for any active or unmounted volume without opening Console.app.
- **Safe Eject + Blocker Detection:** One-click Eject for mounted external drives; if macOS refuses, runs `lsof` to show which app/file is holding the drive open with **Reveal** and **Retry**.
- **One-Click Safe Read-Only Mount:** Runs `diskutil mount readOnly` directly if a volume finishes checking without mounting.
- **Sleep Protection & Unexpected Disconnect Alerts:** Automatically prevents idle sleep while `fsck` is running (`IOPMAssertion`) and warns if a mounted external drive vanishes unexpectedly.
- **Optional Deep S.M.A.R.T.:** Reads drive temperature, power-on hours, and reallocated/pending sectors via `smartctl` when `smartmontools` is installed (`brew install smartmontools`).
- **4-Tab Advanced Settings (`⌘,`):** Configure poll intervals, stall/grace thresholds, menu bar readout mode (`Speed`, `ETA`, `Elapsed`, `Icon Only`), granular per-event notifications, `.dmg`/ignored-volume filters, learned ETA baselines, and `history.json` export.

---

## Architecture

```mermaid
flowchart LR
    K["sysctl KERN_PROC_ALL<br/>(zero-cost idle scan)"] -->|"fsck* PID found"| PS["/bin/ps (LC_ALL=C)<br/>target /dev/rdiskXsY"]
    DA["DiskArbitration<br/>(DASession callbacks)"] --> COORD["CheckCoordinator<br/>(MountWatchCore)"]
    IO["IOKit<br/>(IOBlockStorageDriver + USB Link)"] --> COORD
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

1. Download the latest `MountWatch-<version>-universal.dmg` from [GitHub Releases](https://github.com/PopolQue/MountWatch/releases/latest).
2. Open the `.dmg` and drag **MountWatch.app** into **Applications**.
3. **First-launch Gatekeeper note:** MountWatch is currently ad-hoc signed (no paid Apple Developer ID certificate yet). If macOS warns that it cannot verify the developer, either:
   - Right-click `MountWatch.app` → **Open** (or allow it in **System Settings → Privacy & Security**), **or**
   - Clear the quarantine attribute in Terminal:
     ```bash
     xattr -dr com.apple.quarantine /Applications/MountWatch.app
     ```

### Option B: Build from Source

Requires Swift 6.0+ (Xcode or Apple Command Line Tools):

```bash
git clone https://github.com/PopolQue/MountWatch.git
cd MountWatch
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

## Privacy & Security

- **Zero network access, zero analytics, zero telemetry.**
- **Zero `sudo` required:** Idle detection reads the kernel process table in memory; `/bin/ps` is only invoked while an `fsck*` process is active.
- **Non-destructive by design:** MountWatch never runs write/repair commands on your disks—only read-only inspection (`IOKit`, `DiskArbitration`, `log show`, `lsof`, optional `smartctl`) and safe `diskutil mount readOnly` / `unmountAndEjectDevice`.

See [SECURITY.md](SECURITY.md) for the full privilege and safety model.

---

## Contributing & License

- Contributions welcome! See [CONTRIBUTING.md](CONTRIBUTING.md) and [CHANGELOG.md](CHANGELOG.md).
- Released under the [MIT License](LICENSE).
