import Foundation

public enum UpdateCheckResult: Sendable, Equatable {
    case upToDate(currentVersion: String)
    case updateAvailable(latestVersion: String, releaseURL: URL, releaseTitle: String?, assetDownloadURL: URL? = nil)
    case failed(String)
}

public enum ReleaseUpdateChecker: Sendable {
    private static let latestReleaseAPIURL = URL(string: "https://api.github.com/repos/PopolQue/MountWatch/releases/latest")

    public static func compareVersions(_ lhs: String, _ rhs: String) -> ComparisonResult {
        let leftParts = parseComponents(lhs)
        let rightParts = parseComponents(rhs)
        let count = max(leftParts.count, rightParts.count)
        for idx in 0..<count {
            let l = idx < leftParts.count ? leftParts[idx] : 0
            let r = idx < rightParts.count ? rightParts[idx] : 0
            if l < r { return .orderedAscending }
            if l > r { return .orderedDescending }
        }
        return .orderedSame
    }

    public static func parseGitHubReleaseJSON(_ data: Data, currentVersion: String) -> UpdateCheckResult {
        guard let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let tagName = json["tag_name"] as? String else {
            return .failed(L10n.text("Unexpected response from GitHub Releases."))
        }

        let normalizedLatest = stripVersionPrefix(tagName)
        let normalizedCurrent = stripVersionPrefix(currentVersion)
        let htmlURLString = (json["html_url"] as? String) ?? "https://github.com/PopolQue/MountWatch/releases/latest"
        let releaseURL = URL(string: htmlURLString) ?? URL(fileURLWithPath: "/")
        let releaseName = json["name"] as? String
        let assets = json["assets"] as? [[String: Any]] ?? []
        let dmgURL = assets.compactMap { asset -> URL? in
            guard let name = asset["name"] as? String,
                  name.lowercased().hasSuffix("universal.dmg") || name.lowercased().hasSuffix(".dmg"),
                  let urlStr = asset["browser_download_url"] as? String else {
                return nil
            }
            return URL(string: urlStr)
        }.first
        let zipURL = assets.compactMap { asset -> URL? in
            guard let name = asset["name"] as? String,
                  name.lowercased().hasSuffix("universal.zip") || name.lowercased().hasSuffix(".zip"),
                  let urlStr = asset["browser_download_url"] as? String else {
                return nil
            }
            return URL(string: urlStr)
        }.first
        let assetDownloadURL = dmgURL ?? zipURL

        if compareVersions(normalizedCurrent, normalizedLatest) == .orderedAscending {
            return .updateAvailable(
                latestVersion: normalizedLatest,
                releaseURL: releaseURL,
                releaseTitle: releaseName,
                assetDownloadURL: assetDownloadURL
            )
        }
        return .upToDate(currentVersion: normalizedCurrent)
    }

    public static func checkLatestRelease(currentVersion: String) async -> UpdateCheckResult {
        guard let url = latestReleaseAPIURL else {
            return .failed(L10n.text("Invalid release endpoint."))
        }

        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 10)
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("MountWatch/\(stripVersionPrefix(currentVersion))", forHTTPHeaderField: "User-Agent")

        do {
            let (data, response) = try await URLSession.shared.data(for: request)
            if let http = response as? HTTPURLResponse, !(200..<300).contains(http.statusCode) {
                return .failed(L10n.text("GitHub returned HTTP \(http.statusCode)."))
            }
            return parseGitHubReleaseJSON(data, currentVersion: currentVersion)
        } catch {
            return .failed(error.localizedDescription)
        }
    }

    private static func stripVersionPrefix(_ version: String) -> String {
        let trimmed = version.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.hasPrefix("v") || trimmed.hasPrefix("V") {
            return String(trimmed.dropFirst())
        }
        return trimmed
    }

    private static func parseComponents(_ version: String) -> [Int] {
        let cleaned = stripVersionPrefix(version)
            .split(separator: "-", maxSplits: 1, omittingEmptySubsequences: true)
            .first
            .map(String.init) ?? ""
        return cleaned
            .split(separator: ".")
            .map { Int($0.trimmingCharacters(in: CharacterSet.decimalDigits.inverted)) ?? 0 }
    }
}
