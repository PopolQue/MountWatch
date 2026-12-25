import Foundation
import Testing
@testable import MountWatchCore

@Suite("Localization")
struct LocalizationTests {
    private static let root = URL(fileURLWithPath: #filePath)
        .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()

    private func catalog(_ language: String) throws -> [String: String] {
        let url = Self.root.appendingPathComponent("Resources/Localization/\(language).lproj/Localizable.strings")
        let plist = try PropertyListSerialization.propertyList(from: Data(contentsOf: url), format: nil)
        return try #require(plist as? [String: String])
    }

    private func sources() throws -> [(name: String, text: String)] {
        let files = try #require(FileManager.default.enumerator(at: Self.root.appendingPathComponent("Sources"), includingPropertiesForKeys: nil))
        return try files.compactMap { $0 as? URL }.filter { $0.pathExtension == "swift" }
            .map { ($0.lastPathComponent, try String(contentsOf: $0, encoding: .utf8)) }
    }

    private func german() throws -> Bundle {
        try #require(Bundle(url: Self.root.appendingPathComponent("Resources/Localization/de.lproj")))
    }

    /// Reads the literal that starts at `index` and turns it into its lookup key, as `LocalizedText` does.
    private func key(in text: [Character], at start: Int) -> String {
        var index = start + 1
        var key = ""
        while text[index] != "\"" {
            guard text[index] == "\\" else {
                key.append(text[index])
                index += 1
                continue
            }
            switch text[index + 1] {
            case "(":
                key += "%@"
                index = skipInterpolation(text, from: index + 2)
            case "n":
                key.append("\n")
                index += 2
            default:
                key.append(text[index + 1])
                index += 2
            }
        }
        return key
    }

    private func skipInterpolation(_ text: [Character], from start: Int) -> Int {
        var index = start
        var depth = 1
        while depth > 0 {
            switch text[index] {
            case "(": depth += 1
            case ")": depth -= 1
            case "\"":
                index += 1
                while text[index] != "\"" {
                    if text[index] == "\\" {
                        index = text[index + 1] == "(" ? skipInterpolation(text, from: index + 2) : index + 2
                    } else {
                        index += 1
                    }
                }
            default: break
            }
            index += 1
        }
        return index
    }

    @Test("Every text has a German translation, and every translation is used")
    func catalogsMatchTheCode() throws {
        let english = try catalog("en")
        let german = try catalog("de")
        var symbolic: Set<String> = []
        var texts: Set<String> = []
        for (_, source) in try sources() {
            for match in source.matches(of: /L10n\.tr\(\s*"([^"]+)"|\btr\("(app\.language)"/) {
                symbolic.insert(String(match.1 ?? match.2 ?? ""))
            }
            let characters = Array(source)
            for match in source.matches(of: /L10n\.text\(\s*(?=")/) {
                texts.insert(key(in: characters, at: source.distance(from: source.startIndex, to: match.range.upperBound)))
            }
        }
        #expect(texts.count > 700)
        #expect(Set(english.keys) == symbolic)
        #expect(symbolic.union(texts).subtracting(german.keys).sorted() == [])
        #expect(Set(german.keys).subtracting(symbolic.union(texts)).sorted() == [])
    }

    @Test("Translations use only values the English text has, and keep the spacing around it")
    func placeholdersMatch() throws {
        for (key, value) in try catalog("de") where !key.contains("%d") && key != "app.language" {
            let count = key.components(separatedBy: "%@").count - 1
            let positions = value.matches(of: /%(\d)\$@/).compactMap { Int($0.1) }
            let plain = value.components(separatedBy: "%@").count - 1
            // Symbolic keys like "update.available" don't show which values they take.
            guard count > 0 || key.contains(" ") else { continue }
            #expect(positions.isEmpty || plain == 0, "\(key)")
            #expect(plain <= count && (positions.max() ?? 0) <= count, "\(key)")
            #expect(key.hasPrefix(" ") == value.hasPrefix(" ") && key.hasSuffix(" ") == value.hasSuffix(" "), "\(key)")
        }
    }

    @Test("Views show no text that skips translation")
    func viewsUseTranslatedText() throws {
        let allowed: Set<String> = ["MountWatch", "GitHub", "RO", "English", "Deutsch", "Finder", "fsck"]
        for (name, source) in try sources() where name.hasSuffix("View.swift") || name.hasSuffix("Controls.swift") || name == "StatusBarController.swift" {
            for match in source.matches(of: /(?:Text|Button|Label|Toggle|Picker|Section|Link|TextField|SecureField|DisclosureGroup|Menu|NSMenuItem|help|accessibilityLabel)\(\s*(?:title: )?"([^"\\]*[A-Za-z]{2,}[^"\\]*)"/) {
                #expect(allowed.contains(String(match.1)), "\(name): \(match.1)")
            }
        }
    }

    @Test("Values are filled in the order the translation asks for")
    func rendersValues() throws {
        let text: LocalizedText = "Failed to mount \(3) times in the last \(30) days."
        #expect(text.rendered(with: text.key) == "Failed to mount 3 times in the last 30 days.")
        try L10n.$bundle.withValue(german()) {
            #expect(L10n.text(text) == "In den letzten 30 Tagen 3-mal nicht aktiviert.")
            #expect(L10n.text("SSD endurance used: \(6)%") == "SSD-Lebensdauer verbraucht: 6%")
            #expect(L10n.decimal(3) == "3,0")
            #expect(L10n.languageCode == "de")
            #expect(L10n.inEnglish { L10n.text(text) } == "Failed to mount 3 times in the last 30 days.")
        }
        #expect(L10n.text("Not translated: \("50%@")") == "Not translated: 50%@")
    }

    @Test("In German, the app shows German findings while copied hub reports stay English")
    func reportsStayEnglish() throws {
        let drive = USBHubDeviceNode(id: "1", name: "SSD", speedLabel: "5 Gbps", isStorageDrive: true, wholeDiskBSDName: "disk4")
        let snapshot = USBHubSnapshot(
            id: "p1", displayName: "Hub", macPortLabel: "Port-USB-C@1", powerMode: .busPoweredNoPD,
            portCurrentLimitMilliAmps: 3000, controllerOvercurrentCount: 1, rootNodes: [drive]
        )
        try L10n.$bundle.withValue(german()) {
            let report = HubHealthEvaluator.evaluate(snapshot)
            #expect(report.findings.first?.title == "USB-Überstrom erkannt (1)")
            #expect(report.powerMode.detailLabel == "Bus-Strom (kein USB-C PD)")
            #expect(report.diagnosticText.contains("[CRITICAL] USB Overcurrent Detected (1): Power draw exceeded"))
            #expect(report.diagnosticText.contains("Bus-Powered (No USB-C PD)"))
            #expect(!report.diagnosticText.contains("Überstrom"))
        }
    }
}
