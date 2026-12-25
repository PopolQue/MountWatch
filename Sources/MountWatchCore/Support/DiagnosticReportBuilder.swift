import Foundation

public enum DiagnosticReportBuilder: Sendable {
    public static func buildMarkdownReport(
        appVersion: String,
        appBuild: String,
        macOSVersion: String,
        activeSessions: [ActiveCheckSession],
        externalVolumes: [DiskVolumeInfo],
        diskStats: [String: IOBlockStorageStats],
        diskLinks: [String: DiskLinkInfo],
        diskContexts: [String: DiskBackgroundContext],
        hubReports: [USBHubReport],
        driveLedgers: [String: DriveReliabilityLedger],
        smartReports: [String: SmartHealthReport] = [:],
        assessments: [DriveAssessment] = [],
        customHubAliases: [String: String],
        customDriveAliases: [String: String],
        recentHistory: [CompletedCheckRecord],
        systemLogs: [SystemLogEntry],
        generatedAt: Date = Date()
    ) -> String {
        L10n.inEnglish {
            englishReport(
                appVersion: appVersion,
                appBuild: appBuild,
                macOSVersion: macOSVersion,
                activeSessions: activeSessions,
                externalVolumes: externalVolumes,
                diskStats: diskStats,
                diskLinks: diskLinks,
                diskContexts: diskContexts,
                hubReports: hubReports,
                driveLedgers: driveLedgers,
                smartReports: smartReports,
                assessments: assessments,
                customHubAliases: customHubAliases,
                customDriveAliases: customDriveAliases,
                recentHistory: recentHistory,
                systemLogs: systemLogs,
                generatedAt: generatedAt
            )
        }
    }

    private static func englishReport(
        appVersion: String,
        appBuild: String,
        macOSVersion: String,
        activeSessions: [ActiveCheckSession],
        externalVolumes: [DiskVolumeInfo],
        diskStats: [String: IOBlockStorageStats],
        diskLinks: [String: DiskLinkInfo],
        diskContexts: [String: DiskBackgroundContext],
        hubReports: [USBHubReport],
        driveLedgers: [String: DriveReliabilityLedger],
        smartReports: [String: SmartHealthReport],
        assessments: [DriveAssessment],
        customHubAliases: [String: String],
        customDriveAliases: [String: String],
        recentHistory: [CompletedCheckRecord],
        systemLogs: [SystemLogEntry],
        generatedAt: Date
    ) -> String {
        let iso = ISO8601DateFormatter()
        iso.formatOptions = [.withInternetDateTime]

        var lines: [String] = []
        lines.append("# MountWatch Diagnostic Report")
        lines.append("- Generated: \(iso.string(from: generatedAt))")
        lines.append("- App: MountWatch v\(appVersion) (\(appBuild))")
        lines.append("- macOS: \(macOSVersion)")
        lines.append("")

        lines.append("## Active Filesystem Checks (\(activeSessions.count))")
        if activeSessions.isEmpty {
            lines.append("- None")
        } else {
            for session in activeSessions {
                lines.append("- `/dev/\(session.partitionBSDName)` (\(session.displayVolumeName), \(session.filesystemLabel)): \(session.process.executableName) PID \(session.process.pid), elapsed \(MountWatchFormatters.formatElapsed(session.process.elapsedSeconds)), read \(MountWatchFormatters.formatSpeed(session.readBytesPerSecond)), health: \(session.health.headline)")
            }
        }
        lines.append("")

        let leafVolumes = externalVolumes.filter { !$0.isWholeDisk && !$0.isNonMountableContainerOrScheme }
        lines.append("## External Volumes (\(leafVolumes.count))")
        if leafVolumes.isEmpty {
            lines.append("- None attached")
        } else {
            for vol in leafVolumes {
                let key = CheckHistoryKeys.volumeKey(for: vol, fallbackBSDName: vol.bsdName)
                let aliasNote = customDriveAliases[key].map { " (alias: \($0))" } ?? ""
                let state = vol.isMounted ? "mounted" : "unmounted"
                let fs = (vol.filesystemKind ?? "disk").uppercased()
                let freeNote: String
                if let free = vol.volumeFreeBytes, let total = vol.volumeTotalBytes {
                    let lowFlag = vol.isLowFreeSpace ? " [LOW SPACE]" : ""
                    freeNote = " · \(MountWatchFormatters.formatBytes(free)) free / \(MountWatchFormatters.formatBytes(total))\(lowFlag)"
                } else {
                    freeNote = ""
                }
                let linkNote: String
                if let link = diskLinks[vol.wholeDiskBSDName] {
                    let peakNote = link.downgradedFromPeakLabel.map { " [downgraded from peak \($0)]" } ?? ""
                    linkNote = " · Link: \(link.badgeText)\(peakNote)"
                } else {
                    linkNote = ""
                }
                let statsNote: String
                if let stats = diskStats[vol.wholeDiskBSDName] {
                    statsNote = " · IOKit: \(stats.totalErrors) errors, \(stats.totalRetries) retries"
                } else {
                    statsNote = ""
                }
                let contextNote = diskContexts[vol.bsdName].map { " · Context: \($0.badgeLabel)" } ?? ""
                let smartNote = smartReports[vol.wholeDiskBSDName].map { " · SMART [\($0.source.displayLabel)]: \($0.summary)" } ?? ""
                lines.append("- `/dev/\(vol.bsdName)` **\(vol.displayName)**\(aliasNote) [\(fs), \(state)]\(freeNote)\(linkNote)\(statsNote)\(contextNote)\(smartNote)")
            }
        }
        lines.append("")

        if !assessments.isEmpty {
            lines.append("## Drive Health (\(assessments.count))")
            for drive in assessments {
                lines.append("- **\(drive.name)**: \(drive.verdict.level.label)")
                lines += (drive.verdict.reasons + drive.facts()).map { "  - \($0)" }
            }
            lines.append("")
        }

        lines.append("## USB Hub Topology & Power (\(hubReports.count))")
        if hubReports.isEmpty {
            lines.append("- No external USB hubs detected")
        } else {
            for report in hubReports {
                let alias = customHubAliases[report.effectiveHardwareKey]
                lines.append("```")
                lines.append(report.diagnosticText(alias: alias))
                lines.append("```")
            }
        }
        lines.append("")

        lines.append("## Drive Reliability Ledger (\(driveLedgers.count))")
        if driveLedgers.isEmpty {
            lines.append("- No recorded drive reliability history")
        } else {
            for ledger in driveLedgers.values.sorted(by: { $0.volumeName.localizedCaseInsensitiveCompare($1.volumeName) == .orderedAscending }) {
                let repairNote = ledger.recentDurationProgression.map { " · Repairs: \($0)" } ?? ""
                lines.append("- **\(ledger.volumeName)** (`\(ledger.volumeKey)`) [\(ledger.tier.label)]: \(ledger.summaryLine)\(repairNote)")
            }
        }
        lines.append("")

        lines.append("## Recent Checks (\(min(10, recentHistory.count)))")
        if recentHistory.isEmpty {
            lines.append("- None")
        } else {
            for record in recentHistory.prefix(10) {
                lines.append("- \(iso.string(from: record.finishedAt)): \(record.volumeName) (`/dev/\(record.bsdName)`, \(record.filesystem)) — \(MountWatchFormatters.formatElapsed(record.durationSeconds)), errors R:\(record.readErrors)/W:\(record.writeErrors)")
            }
        }

        if !systemLogs.isEmpty {
            lines.append("")
            lines.append("## Recent System Logs (\(min(20, systemLogs.count)))")
            for entry in systemLogs.suffix(20) {
                lines.append("- `\(entry.timestamp)` [\(entry.level)] \(entry.process): \(entry.message)")
            }
        }

        return lines.joined(separator: "\n")
    }
}
