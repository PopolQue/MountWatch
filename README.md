# MountWatch

A lightweight macOS menu bar utility that surfaces live visibility into silent background `fsck_*` filesystem checks (especially on exFAT/FAT32 external drives) before macOS mounts them.

## Why MountWatch Exists

When an external drive (such as a large exFAT HDD) is disconnected uncleanly, macOS `diskarbitrationd` automatically launches `fsck_exfat -y /dev/rdiskXsY` in the background before mounting the volume. Until that check completes—which can take 15–60+ minutes on a full spinning drive—Finder shows nothing, Disk Utility can hang on "Loading disks...", and third-party drive tools report unreadable volumes. Users frequently unplug the drive mid-repair thinking it is dead.

MountWatch makes that invisible process transparent, without requiring `sudo`.

## Architecture (Zero-Sudo)

- **Tier 1 Process Discovery (`sysctl KERN_PROC_ALL`)**: In-memory kernel process table scan (`< 0.3 ms`, zero child processes when idle) detects any running `fsck` or `fsck_*` (`fsck_exfat`, `fsck_apfs`, `fsck_hfs`, `fsck_msdos`, `fsck_udf`, `fsck_fskit`, `fsck_cs`).
- **Tier 2 Command Inspection (`/bin/ps`)**: Invoked *only* when an `fsck` PID is active, using macOS's setuid `/bin/ps` with `LC_ALL=C` to extract the target `/dev/rdiskXsY` partition, flags (`-y`, `-n`, `-p`), CPU%, and elapsed time.
- **`DiskArbitration` (`DASession`)**: Tracks attached external volumes (including unmounted partitions) in real time and wakes the monitor immediately on device attach/change/remove.
- **`IOKit` (`IOBlockStorageDriver`)**: Reads live `Bytes (Read/Write)`, `Operations (Read/Write)`, `Errors (Read/Write)`, and `Retries (Read/Write)` for the physical drive to compute MB/s throughput, IOPS, and hardware health.
- **`IOPMAssertion`**: Automatically prevents idle system sleep while a background filesystem check is active.

## Requirements

- macOS 15.0+ (Sequoia)
- Swift 6.0+ (Xcode or Apple Command Line Tools)

## Build, Test & Run

```bash
# Run unit tests
make test

# Build and bundle dist/MountWatch.app (ad-hoc signed menu bar app)
make app

# Build and launch MountWatch.app
make run
```

## Demo / Simulation Mode

Open the MountWatch menu bar popover and expand **Settings & Simulation** to test **Healthy exFAT Scan**, **Hardware Read Errors**, **Stalled Scan**, and completion outcomes (**Mounted**, **Interrupted**, **Failed to Mount**) without needing a dirty drive.
