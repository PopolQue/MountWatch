import AppIntents
import Foundation
import MountWatchCore

// These intents are not visible in the Shortcuts app yet: that needs a Metadata.appintents bundle, which
// `swift build` does not produce (Xcode's appintentsmetadataprocessor does). Don't advertise them until
// scripts/build-app.sh generates it.

@available(macOS 15.0, *)
struct EjectAllExternalDrivesIntent: AppIntent {
    static let title: LocalizedStringResource = "Eject All External Drives"
    static let description = IntentDescription(
        "Safely ejects all mounted external drives while skipping any volume with an active fsck repair."
    )
    static let openAppWhenRun: Bool = false

    func perform() async throws -> some IntentResult & ProvidesDialog {
        let count = await MainActor.run {
            let store = MountWatchStore.shared
            let targets = store.mountedExternalVolumes.count
            if targets > 0 {
                store.ejectAllExternalDrives()
            }
            return targets
        }
        if count == 0 {
            return .result(dialog: "No mounted external drives to eject.")
        }
        return .result(dialog: "Ejecting \(count) mounted external \(count == 1 ? "volume" : "volumes") cleanly.")
    }
}

@available(macOS 15.0, *)
struct GetExternalStorageStatusIntent: AppIntent {
    static let title: LocalizedStringResource = "Get External Storage Status"
    static let description = IntentDescription(
        "Reports active fsck repairs and mounted external volumes tracked by MountWatch."
    )
    static let openAppWhenRun: Bool = false

    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        let summary = await MainActor.run {
            let store = MountWatchStore.shared
            let active = store.activeSessions.count
            let mounted = store.mountedExternalVolumes.count
            let unmounted = store.unmountedExternalVolumes.count
            if active > 0 {
                let names = store.activeSessions.map(\.displayVolumeName).joined(separator: ", ")
                return "Active fsck checks (\(active)): \(names). Mounted external volumes: \(mounted)."
            }
            if unmounted > 0 {
                return "No active fsck checks. \(mounted) mounted, \(unmounted) unmounted external \(unmounted == 1 ? "volume" : "volumes")."
            }
            return "All clear: \(mounted) external \(mounted == 1 ? "volume" : "volumes") mounted, no active fsck checks."
        }
        return .result(value: summary, dialog: IntentDialog(stringLiteral: summary))
    }
}

@available(macOS 15.0, *)
struct RunSmartCheckIntent: AppIntent {
    static let title: LocalizedStringResource = "Check External Drive S.M.A.R.T. Health"
    static let description = IntentDescription(
        "Reads native IOKit or smartctl S.M.A.R.T. telemetry for connected external drives."
    )
    static let openAppWhenRun: Bool = false

    @Parameter(title: "Disk BSD Name (optional)")
    var diskBSDName: String?

    func perform() async throws -> some IntentResult & ReturnsValue<String> & ProvidesDialog {
        let targets: [String] = await MainActor.run {
            if let diskBSDName, !diskBSDName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return [MountWatchFormatters.extractWholeDiskBSDName(from: diskBSDName)]
            }
            var seen = Set<String>()
            var ordered: [String] = []
            for vol in MountWatchStore.shared.externalVolumes where !vol.isVirtualDiskImage {
                if seen.insert(vol.wholeDiskBSDName).inserted {
                    ordered.append(vol.wholeDiskBSDName)
                }
            }
            return ordered
        }

        if targets.isEmpty {
            let msg = "No external disks attached."
            return .result(value: msg, dialog: IntentDialog(stringLiteral: msg))
        }

        let reader = SmartCtlReader()
        let customPath = await MainActor.run { MountWatchStore.shared.settings.customSmartCtlPath }
        var lines: [String] = []
        for disk in targets {
            let result = await reader.readSmartHealth(forWholeDiskBSDName: disk, customPath: customPath)
            switch result {
            case .report(let report):
                let limit = await MainActor.run { MountWatchStore.shared.smartTemperatureLimit(for: report) }
                lines.append("/dev/\(disk): \(report.health(temperatureWarningCelsius: limit).label) — \(report.summary)")
            case .notInstalled:
                lines.append("/dev/\(disk): S.M.A.R.T. unavailable (install smartmontools for USB bridges)")
            case .unsupported(let reason):
                lines.append("/dev/\(disk): \(reason)")
            }
        }
        let combined = lines.joined(separator: "\n")
        return .result(value: combined, dialog: IntentDialog(stringLiteral: combined))
    }
}

@available(macOS 15.0, *)
struct MountWatchShortcutsProvider: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: GetExternalStorageStatusIntent(),
            phrases: [
                "Check external drives in \(.applicationName)",
                "Get storage status in \(.applicationName)",
            ],
            shortTitle: "Storage Status",
            systemImageName: "externaldrive.badge.checkmark"
        )
        AppShortcut(
            intent: EjectAllExternalDrivesIntent(),
            phrases: [
                "Eject all drives in \(.applicationName)",
                "Safely eject external drives with \(.applicationName)",
            ],
            shortTitle: "Eject All Drives",
            systemImageName: "eject.fill"
        )
        AppShortcut(
            intent: RunSmartCheckIntent(),
            phrases: [
                "Check drive SMART health in \(.applicationName)",
            ],
            shortTitle: "Check S.M.A.R.T.",
            systemImageName: "heart.text.square"
        )
    }
}
