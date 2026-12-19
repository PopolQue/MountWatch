# Contributing to MountWatch

Thank you for considering contributing to **MountWatch**!

## Development Setup

MountWatch is a pure Swift Package Manager project with zero external dependencies—you only need **macOS 15+** and **Swift 6.0+** (either full Xcode or Apple Command Line Tools).

```bash
git clone https://github.com/PopolQue/MountWatch.git
cd MountWatch

# Run all unit tests
make test

# Build & launch local .app bundle
make run

# Build Universal (arm64 + x86_64) release bundle
make universal
```

## Project Layout

- `Sources/MountWatchCore/` — Platform/system engine and pure models (no UI imports; fully unit-testable):
  - `Models/` — `Sendable` value types and formatters (`DiskModels.swift`).
  - `System/` — `sysctl`/`/bin/ps` scanning, `DiskArbitration`, `IOKit` stats & USB link readers, `SystemLogReader`, `LsofParser`, `SmartCtlReader`, `SleepPreventer`.
  - `Storage/` — `FileCheckHistoryStore` for persistent baselines, learned ETA, and the Drive Reliability Ledger.
  - `Engine/` — `CheckCoordinator` state machine.
- `Sources/MountWatch/` — AppKit `NSStatusItem` + `NSPopover` status bar app (SwiftUI popover/settings views), `DiskActionService`, notifications, and views.
- `Sources/MountWatchCLI/` — Bundled `mountwatch` command-line tool (`status`, `hubs`, `ledger`, `smart`, `wait`).
- `Sources/MountWatchIOKitSmart/` — C bridge (`IOKit`/`IONVMeSMARTInterface`/`IOATASMARTInterface`) for native zero-dependency S.M.A.R.T.
- `Tests/MountWatchCoreTests/` — Swift Testing (`import Testing`) unit test suites.
- `scripts/` — `.app` bundling, icon generation (`generate-icon.swift`), release DMG/ZIP packaging, and the promo video renderer (`render-promo*.swift`).

## Guidelines

1. **Swift 6 Strict Concurrency:** Keep `MountWatchCore` types `Sendable`, isolate UI state to `@MainActor`, and never pass `@MainActor`-inferred closures to background XPC/Obj-C callbacks.
2. **Testable Parsers:** Keep CLI/system output parsing (`PsOutputParser`, `LsofParser`, `SystemLogParser`, `SmartCtlParser`, `USBLinkParser`) in pure, deterministic functions with unit tests.
3. **Zero-Sudo & Non-Destructive:** Do not add commands that write to or mutate filesystems (`fsck`, `diskutil repairDisk`, `kill -9` without user consent, etc.).
4. **Menu Bar UI Polish:** Keep `PopoverRootView` sized via `.fixedSize(horizontal: false, vertical: true)` (no outer `ScrollView` wrapping the root), use `.monospacedDigit()` for changing metrics, and respect `accessibilityReduceMotion`.
5. **Testing Framework:** Use Apple's `Testing` framework (`import Testing`, `@Suite`, `@Test`, `#expect`) so tests run cleanly under both Xcode and Command Line Tools.

## Pull Request Checklist

- [ ] `make test` passes with zero warnings or errors.
- [ ] `make universal` builds and passes `codesign --verify`.
- [ ] Any new parser or state-machine logic includes unit tests in `Tests/MountWatchCoreTests/`.
- [ ] `CHANGELOG.md` updated under `[Unreleased]` if user-facing behavior changed.
