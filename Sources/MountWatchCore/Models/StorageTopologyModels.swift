import Foundation

public enum SignalPipeStyle: Int, Comparable, Sendable, Equatable {
    case muted = 0
    case highSpeed = 1
    case bottleneck = 2
    case activeScan = 3
    case fault = 4

    public static func < (lhs: SignalPipeStyle, rhs: SignalPipeStyle) -> Bool {
        lhs.rawValue < rhs.rawValue
    }
}

public enum StorageTreeNodeKind: Sendable, Equatable {
    case macPort(portLabel: String, totalMilliAmps: Int?, limitMilliAmps: Int?)
    case hubEnclosure(report: USBHubReport)
    case usbRootLane(label: String, speedLabel: String?)
    case subHub(
        name: String,
        speedLabel: String?,
        occupiedPorts: Int?,
        totalPorts: Int?,
        isBottleneck: Bool,
        allocatedMilliAmps: Int?
    )
    case physicalDisk(
        wholeDiskBSDName: String,
        displayName: String,
        hardwareSubtitle: String?,
        speedLabel: String?,
        isDegradedUSB2: Bool,
        allocatedMilliAmps: Int?,
        portLimitMilliAmps: Int?,
        portNumber: Int? = nil,
        isSuperSpeedSlot: Bool = false,
        mediaSizeBytes: UInt64?,
        stats: IOBlockStorageStats?,
        link: DiskLinkInfo?,
        volumes: [DiskVolumeInfo],
        activeSession: ActiveCheckSession?
    )
    case volumeLeaf(volume: DiskVolumeInfo, activeSession: ActiveCheckSession?)
    case peripheral(name: String, speedLabel: String?, allocatedMilliAmps: Int?)
    case openPorts(openCount: Int, speedLabel: String?, isSuperSpeed: Bool)
}

public struct StorageTreeNode: Identifiable, Sendable, Equatable {
    public let id: String
    public let kind: StorageTreeNodeKind
    public let pipeStyle: SignalPipeStyle
    public let isAutoExpanded: Bool
    public let children: [StorageTreeNode]

    public init(
        id: String,
        kind: StorageTreeNodeKind,
        pipeStyle: SignalPipeStyle,
        isAutoExpanded: Bool = true,
        children: [StorageTreeNode] = []
    ) {
        self.id = id
        self.kind = kind
        self.pipeStyle = pipeStyle
        self.isAutoExpanded = isAutoExpanded
        self.children = children
    }
}

public enum StorageTopologyTreeBuilder: Sendable {
    public static func buildTree(
        hubReports: [USBHubReport],
        externalVolumes: [DiskVolumeInfo],
        diskStats: [String: IOBlockStorageStats],
        diskLinks: [String: DiskLinkInfo],
        activeSessions: [ActiveCheckSession]
    ) -> [StorageTreeNode] {
        var leafVolumesByDisk: [String: [DiskVolumeInfo]] = [:]
        var fallbackWholeDiskByDisk: [String: DiskVolumeInfo] = [:]

        for volume in externalVolumes {
            guard !volume.isNonMountableContainerOrScheme else { continue }
            let whole = MountWatchFormatters.extractWholeDiskBSDName(from: volume.wholeDiskBSDName)
            guard !whole.isEmpty else { continue }
            if volume.isWholeDisk {
                if volume.isMountable, fallbackWholeDiskByDisk[whole] == nil {
                    fallbackWholeDiskByDisk[whole] = volume
                }
            } else {
                leafVolumesByDisk[whole, default: []].append(volume)
            }
        }
        for (whole, wholeVol) in fallbackWholeDiskByDisk where leafVolumesByDisk[whole]?.isEmpty != false {
            leafVolumesByDisk[whole] = [wholeVol]
        }

        var sessionByPartition: [String: ActiveCheckSession] = [:]
        var sessionByWholeDisk: [String: ActiveCheckSession] = [:]
        for session in activeSessions {
            sessionByPartition[session.partitionBSDName] = session
            let whole = MountWatchFormatters.extractWholeDiskBSDName(from: session.wholeDiskBSDName)
            if !whole.isEmpty, sessionByWholeDisk[whole] == nil {
                sessionByWholeDisk[whole] = session
            }
        }

        var coveredWholeDisks: Set<String> = []
        var rootNodes: [StorageTreeNode] = []

        for report in hubReports {
            for bsd in report.attachedWholeDiskBSDNames {
                coveredWholeDisks.insert(MountWatchFormatters.extractWholeDiskBSDName(from: bsd))
            }

            let hubDeviceNodes = report.rootNodes.filter(\.isHub)
            let directDeviceNodes = report.rootNodes.filter { !$0.isHub }

            var enclosureChildren: [StorageTreeNode] = []

            if !directDeviceNodes.isEmpty {
                let builtDirect = directDeviceNodes.map {
                    buildNode(
                        from: $0,
                        hubReport: report,
                        leafVolumesByDisk: leafVolumesByDisk,
                        diskStats: diskStats,
                        diskLinks: diskLinks,
                        sessionByPartition: sessionByPartition,
                        sessionByWholeDisk: sessionByWholeDisk
                    )
                }

                if !hubDeviceNodes.isEmpty {
                    let bestSpeed = directDeviceNodes.compactMap(\.speedLabel).first { $0.contains("Gbps") }
                        ?? directDeviceNodes.compactMap(\.speedLabel).first
                    let laneLabel = bestSpeed.map { ($0.contains("Gbps") ? "USB 3" : "USB 2.0") + L10n.text(" Root (\($0))") } ?? L10n.text("USB Root")
                    let lanePipe = maxChildPipe(builtDirect, fallback: .highSpeed)
                    enclosureChildren.append(
                        StorageTreeNode(
                            id: "\(report.id)-root-lane",
                            kind: .usbRootLane(label: laneLabel, speedLabel: bestSpeed),
                            pipeStyle: lanePipe,
                            isAutoExpanded: true,
                            children: builtDirect
                        )
                    )
                } else {
                    enclosureChildren.append(contentsOf: builtDirect)
                }
            } else if report.idleSuperSpeedPortCount > 0 && !hubDeviceNodes.isEmpty {
                let ssSpeed = report.superSpeedRootSpeedLabel ?? "5 Gbps"
                let openCount = report.idleSuperSpeedPortCount
                let laneLabel = L10n.text("USB 3 Root (\(ssSpeed) · 0/\(openCount) ports)")
                enclosureChildren.append(
                    StorageTreeNode(
                        id: "\(report.id)-idle-ss-lane",
                        kind: .usbRootLane(label: laneLabel, speedLabel: ssSpeed),
                        pipeStyle: .muted,
                        isAutoExpanded: true,
                        children: [
                            StorageTreeNode(
                                id: "\(report.id)-idle-ss-open",
                                kind: .openPorts(openCount: openCount, speedLabel: ssSpeed, isSuperSpeed: true),
                                pipeStyle: .muted,
                                isAutoExpanded: true,
                                children: []
                            )
                        ]
                    )
                )
            }

            for hubNode in hubDeviceNodes {
                enclosureChildren.append(
                    buildNode(
                        from: hubNode,
                        hubReport: report,
                        leafVolumesByDisk: leafVolumesByDisk,
                        diskStats: diskStats,
                        diskLinks: diskLinks,
                        sessionByPartition: sessionByPartition,
                        sessionByWholeDisk: sessionByWholeDisk
                    )
                )
            }

            var enclosurePipe = maxChildPipe(enclosureChildren, fallback: .highSpeed)
            if report.overallSeverity == .critical {
                enclosurePipe = .fault
            } else if report.hasActiveFsckOnHub && enclosurePipe < .activeScan {
                enclosurePipe = .activeScan
            }

            let enclosureNode = StorageTreeNode(
                id: "\(report.id)-enclosure",
                kind: .hubEnclosure(report: report),
                pipeStyle: enclosurePipe,
                isAutoExpanded: true,
                children: enclosureChildren
            )

            let portTitle = report.macPortLabel.map { "\($0) (Mac)" } ?? L10n.text("USB Port (Mac)")
            rootNodes.append(
                StorageTreeNode(
                    id: "mac-\(report.id)",
                    kind: .macPort(
                        portLabel: portTitle,
                        totalMilliAmps: report.totalAllocatedMilliAmps,
                        limitMilliAmps: report.portCurrentLimitMilliAmps
                    ),
                    pipeStyle: enclosurePipe,
                    isAutoExpanded: true,
                    children: [enclosureNode]
                )
            )
        }

        // Remaining external disks not attached through a hub report (direct-to-Mac, Thunderbolt, Disk Images, or active sessions)
        var remainingWholeDisks = Set(leafVolumesByDisk.keys).subtracting(coveredWholeDisks)
        for session in activeSessions {
            let whole = MountWatchFormatters.extractWholeDiskBSDName(from: session.wholeDiskBSDName)
            if !whole.isEmpty && !coveredWholeDisks.contains(whole) {
                remainingWholeDisks.insert(whole)
            }
        }

        var directGroups: [String: [String]] = [:]
        for whole in remainingWholeDisks.sorted() {
            let volumes = leafVolumesByDisk[whole] ?? []
            let firstVol = volumes.first ?? sessionByWholeDisk[whole]?.volume
            let link = diskLinks[whole] ?? sessionByWholeDisk[whole]?.linkInfo
            let groupLabel: String
            if let macPort = link?.macPortLabel, !macPort.isEmpty {
                groupLabel = "\(macPort) (Mac)"
            } else if firstVol?.isVirtualDiskImage == true {
                groupLabel = L10n.text("Disk Images")
            } else {
                groupLabel = L10n.text("Direct to Mac")
            }
            directGroups[groupLabel, default: []].append(whole)
        }

        for groupLabel in directGroups.keys.sorted() {
            let diskNames = directGroups[groupLabel] ?? []
            var diskNodes: [StorageTreeNode] = []
            var totalAmps = 0
            var hasAmps = false
            var limitAmps: Int?

            for whole in diskNames {
                let volumes = leafVolumesByDisk[whole] ?? []
                let session = sessionByWholeDisk[whole]
                let link = diskLinks[whole] ?? session?.linkInfo
                let stats = diskStats[whole] ?? session?.latestStats
                if let mA = link?.busCurrentMilliAmps {
                    totalAmps += mA
                    hasAmps = true
                }
                if let lim = link?.portCurrentLimitMilliAmps {
                    limitAmps = max(limitAmps ?? 0, lim)
                }

                diskNodes.append(
                    buildPhysicalDiskNode(
                        id: "direct-\(whole)",
                        wholeDiskBSDName: whole,
                        preferredName: volumes.first?.displayName ?? session?.displayVolumeName ?? whole,
                        hardwareSubtitle: volumes.first?.hardwareSubtitle ?? session?.volume?.hardwareSubtitle,
                        speedLabel: link?.usbSpeedLabel ?? link?.protocolName,
                        isDegradedUSB2: link?.isDegradedUSB2 ?? false,
                        allocatedMilliAmps: link?.busCurrentMilliAmps,
                        portLimitMilliAmps: link?.portCurrentLimitMilliAmps,
                        portFaultCount: link?.portFaultCount ?? 0,
                        mediaSizeBytes: volumes.first?.mediaSizeBytes ?? session?.volume?.mediaSizeBytes,
                        stats: stats,
                        link: link,
                        volumes: volumes,
                        sessionByPartition: sessionByPartition,
                        fallbackSession: session
                    )
                )
            }

            let rootPipe = maxChildPipe(diskNodes, fallback: .highSpeed)
            rootNodes.append(
                StorageTreeNode(
                    id: "mac-direct-\(groupLabel)",
                    kind: .macPort(
                        portLabel: groupLabel,
                        totalMilliAmps: hasAmps ? totalAmps : nil,
                        limitMilliAmps: limitAmps
                    ),
                    pipeStyle: rootPipe,
                    isAutoExpanded: true,
                    children: diskNodes
                )
            )
        }

        return rootNodes
    }

    private static func buildNode(
        from deviceNode: USBHubDeviceNode,
        hubReport: USBHubReport,
        leafVolumesByDisk: [String: [DiskVolumeInfo]],
        diskStats: [String: IOBlockStorageStats],
        diskLinks: [String: DiskLinkInfo],
        sessionByPartition: [String: ActiveCheckSession],
        sessionByWholeDisk: [String: ActiveCheckSession]
    ) -> StorageTreeNode {
        if deviceNode.isHub {
            var children = deviceNode.children.map {
                buildNode(
                    from: $0,
                    hubReport: hubReport,
                    leafVolumesByDisk: leafVolumesByDisk,
                    diskStats: diskStats,
                    diskLinks: diskLinks,
                    sessionByPartition: sessionByPartition,
                    sessionByWholeDisk: sessionByWholeDisk
                )
            }

            if let total = deviceNode.hubPortCount,
               let occupied = deviceNode.occupiedPortCount,
               total > occupied {
                let openCount = total - occupied
                children.append(
                    StorageTreeNode(
                        id: "\(deviceNode.id)-open-ports",
                        kind: .openPorts(
                            openCount: openCount,
                            speedLabel: deviceNode.speedLabel,
                            isSuperSpeed: !deviceNode.isDegradedUSB2
                        ),
                        pipeStyle: .muted,
                        isAutoExpanded: true,
                        children: []
                    )
                )
            }

            let containsStorage = children.contains { containsStorageOrActive($0) }
            let hasBottleneckedStorage = children.contains { containsBottleneckedStorage($0) }
            let isBottleneck = deviceNode.isDegradedUSB2 && hasBottleneckedStorage
            var pipe = maxChildPipe(children, fallback: isBottleneck ? .bottleneck : .muted)
            if deviceNode.portFaults.totalFaults > 0 {
                pipe = .fault
            } else if isBottleneck && pipe < .bottleneck {
                pipe = .bottleneck
            }

            return StorageTreeNode(
                id: deviceNode.id,
                kind: .subHub(
                    name: deviceNode.name,
                    speedLabel: deviceNode.speedLabel,
                    occupiedPorts: deviceNode.occupiedPortCount,
                    totalPorts: deviceNode.hubPortCount,
                    isBottleneck: isBottleneck,
                    allocatedMilliAmps: deviceNode.allocatedMilliAmps
                ),
                pipeStyle: pipe,
                isAutoExpanded: containsStorage || pipe >= .bottleneck,
                children: children
            )
        }

        if deviceNode.isStorageDrive, let rawBSD = deviceNode.wholeDiskBSDName {
            let whole = MountWatchFormatters.extractWholeDiskBSDName(from: rawBSD)
            let volumes = leafVolumesByDisk[whole] ?? []
            let session = sessionByWholeDisk[whole]
            let link = diskLinks[whole] ?? session?.linkInfo
            let stats = diskStats[whole] ?? session?.latestStats

            let isThrottledUSB2 = (deviceNode.isDegradedUSB2 && !deviceNode.isNativeUSB2Only)
                || (link?.isDegradedUSB2 ?? false)

            return buildPhysicalDiskNode(
                id: "\(deviceNode.id)-\(whole)",
                wholeDiskBSDName: whole,
                preferredName: volumes.first?.displayName ?? deviceNode.volumeDisplayName ?? deviceNode.name,
                hardwareSubtitle: volumes.first?.hardwareSubtitle ?? deviceNode.name,
                speedLabel: deviceNode.speedLabel ?? link?.usbSpeedLabel,
                isDegradedUSB2: isThrottledUSB2,
                allocatedMilliAmps: deviceNode.allocatedMilliAmps ?? link?.busCurrentMilliAmps,
                portLimitMilliAmps: deviceNode.portLimitMilliAmps ?? link?.portCurrentLimitMilliAmps,
                portNumber: deviceNode.portNumber,
                isSuperSpeedSlot: deviceNode.isSuperSpeedSlot,
                portFaultCount: deviceNode.portFaults.totalFaults,
                mediaSizeBytes: volumes.first?.mediaSizeBytes ?? session?.volume?.mediaSizeBytes,
                stats: stats,
                link: link,
                volumes: volumes,
                sessionByPartition: sessionByPartition,
                fallbackSession: session
            )
        }

        let peripheralPipe: SignalPipeStyle = deviceNode.portFaults.totalFaults > 0 ? .fault : .muted
        return StorageTreeNode(
            id: deviceNode.id,
            kind: .peripheral(
                name: deviceNode.name,
                speedLabel: deviceNode.speedLabel,
                allocatedMilliAmps: deviceNode.allocatedMilliAmps
            ),
            pipeStyle: peripheralPipe,
            isAutoExpanded: true,
            children: []
        )
    }

    private static func buildPhysicalDiskNode(
        id: String,
        wholeDiskBSDName: String,
        preferredName: String,
        hardwareSubtitle: String?,
        speedLabel: String?,
        isDegradedUSB2: Bool,
        allocatedMilliAmps: Int?,
        portLimitMilliAmps: Int?,
        portNumber: Int? = nil,
        isSuperSpeedSlot: Bool = false,
        portFaultCount: Int,
        mediaSizeBytes: UInt64?,
        stats: IOBlockStorageStats?,
        link: DiskLinkInfo?,
        volumes: [DiskVolumeInfo],
        sessionByPartition: [String: ActiveCheckSession],
        fallbackSession: ActiveCheckSession?
    ) -> StorageTreeNode {
        let hasFault = (stats?.totalErrors ?? 0) > 0
            || fallbackSession?.health.severity == .critical
            || portFaultCount > 0
        let hasActiveScan = fallbackSession != nil || volumes.contains { sessionByPartition[$0.bsdName] != nil }

        let diskPipe: SignalPipeStyle
        if hasFault {
            diskPipe = .fault
        } else if hasActiveScan {
            diskPipe = .activeScan
        } else if isDegradedUSB2 || link?.downgradedFromPeakLabel != nil {
            diskPipe = .bottleneck
        } else {
            diskPipe = .highSpeed
        }

        let volumeChildren: [StorageTreeNode]
        if volumes.count >= 2 {
            volumeChildren = volumes.map { vol in
                let volSession = sessionByPartition[vol.bsdName]
                let volPipe: SignalPipeStyle
                if volSession?.health.severity == .critical {
                    volPipe = .fault
                } else if volSession != nil {
                    volPipe = .activeScan
                } else {
                    volPipe = diskPipe
                }
                return StorageTreeNode(
                    id: "\(id)-vol-\(vol.bsdName)",
                    kind: .volumeLeaf(volume: vol, activeSession: volSession),
                    pipeStyle: volPipe,
                    isAutoExpanded: true,
                    children: []
                )
            }
        } else {
            volumeChildren = []
        }

        return StorageTreeNode(
            id: id,
            kind: .physicalDisk(
                wholeDiskBSDName: wholeDiskBSDName,
                displayName: preferredName,
                hardwareSubtitle: hardwareSubtitle,
                speedLabel: speedLabel,
                isDegradedUSB2: isDegradedUSB2,
                allocatedMilliAmps: allocatedMilliAmps,
                portLimitMilliAmps: portLimitMilliAmps,
                portNumber: portNumber,
                isSuperSpeedSlot: isSuperSpeedSlot,
                mediaSizeBytes: mediaSizeBytes,
                stats: stats,
                link: link,
                volumes: volumes,
                activeSession: fallbackSession
            ),
            pipeStyle: diskPipe,
            isAutoExpanded: true,
            children: volumeChildren
        )
    }

    private static func maxChildPipe(_ nodes: [StorageTreeNode], fallback: SignalPipeStyle) -> SignalPipeStyle {
        let nonMuted = nodes.map(\.pipeStyle).filter { $0 != .muted }
        if let maxStyle = nonMuted.max() {
            return maxStyle
        }
        return nodes.map(\.pipeStyle).max() ?? fallback
    }

    private static func containsStorageOrActive(_ node: StorageTreeNode) -> Bool {
        switch node.kind {
        case .physicalDisk, .volumeLeaf:
            return true
        default:
            return node.children.contains { containsStorageOrActive($0) }
        }
    }

    private static func containsBottleneckedStorage(_ node: StorageTreeNode) -> Bool {
        switch node.kind {
        case .physicalDisk(_, _, _, _, let isDegradedUSB2, _, _, _, _, _, _, _, _, _):
            return isDegradedUSB2
        default:
            return node.children.contains { containsBottleneckedStorage($0) }
        }
    }
}
