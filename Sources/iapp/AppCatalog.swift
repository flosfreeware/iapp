import AppKit
import OSLog

struct LaunchableApp: Hashable {
    let name: String
    let url: URL
    let searchNames: [String]
    let isExcludedFromSearch: Bool
}

/// A fresh index is built whenever the search bar opens. Call `scan()` away
/// from the UI thread because filesystem enumeration can occasionally stall.
final class AppCatalog {
    private let logger = Logger(subsystem: "com.iapp.launcher", category: "catalog")

    static func bestMatch(for query: String, in apps: [LaunchableApp]) -> LaunchableApp? {
        let normalizedQuery = normalize(query)
        guard !normalizedQuery.isEmpty else { return nil }
        let ranked = apps.map { app in
            let bestScore = app.searchNames
                .map { score(normalizedQuery, against: normalize($0)) }
                .max() ?? 0
            return (app, bestScore)
        }
        guard let best = ranked.max(by: { $0.1 < $1.1 }), best.1 >= 6_000 else { return nil }
        return best.0
    }

    func scan() -> [LaunchableApp] {
        let startedAt = Date()
        let roots = [
            "~/Applications",
            "/Applications",
            "/System/Applications",
            "/System/Applications/Utilities",
            "/Applications/Xcode.app/Contents/Applications",
        ]
            .map { NSString(string: $0).expandingTildeInPath }
            .map(URL.init(fileURLWithPath:))
        var found: [String: LaunchableApp] = [:]

        for root in roots {
            // DirectoryEnumerator can omit a top-level app package when asked to
            // skip package descendants. Index direct children explicitly (Safari
            // lives at /Applications/Safari.app on this Mac).
            if let directChildren = try? FileManager.default.contentsOfDirectory(
                at: root,
                includingPropertiesForKeys: nil,
                options: []
            ) {
                for url in directChildren where url.pathExtension == "app" {
                    register(url, into: &found)
                }
            }
            guard let enumerator = FileManager.default.enumerator(
                at: root,
                includingPropertiesForKeys: [.isDirectoryKey],
                options: [.skipsPackageDescendants]
            ) else { continue }
            for case let url as URL in enumerator where url.pathExtension == "app" {
                register(url, into: &found)
            }
        }
        // Finder is a real, user-facing application but lives among CoreServices
        // helpers and agents, so index it without scanning that noisy directory.
        register(URL(fileURLWithPath: "/System/Library/CoreServices/Finder.app"), into: &found)
        let apps = found.values.sorted { $0.name.localizedCaseInsensitiveCompare($1.name) == .orderedAscending }
        logger.notice("Catalog scan found \(apps.count, privacy: .public) apps in \(Date().timeIntervalSince(startedAt), format: .fixed(precision: 3), privacy: .public)s")
        return apps
    }

    private func register(_ url: URL, into apps: inout [String: LaunchableApp]) {
        guard FileManager.default.fileExists(atPath: url.path) else { return }
        // Some system apps (notably Safari) appear in /Applications as a
        // symlink. Use the actual bundle for opening and icon lookup so AppKit
        // does not draw the alias-arrow badge over the app icon.
        let resolvedURL = url.resolvingSymlinksInPath()
        let bundle = Bundle(url: resolvedURL)
        let key = bundle?.bundleIdentifier ?? resolvedURL.path
        guard apps[key] == nil else { return }
        // The bundle filename carries the user-facing product name. Some apps
        // (notably Visual Studio Code) use a terse internal display name such
        // as “Code”, which makes their full product name unsearchable.
        let name = resolvedURL.deletingPathExtension().lastPathComponent
        var searchNames = [name]
        for key in ["CFBundleDisplayName", "CFBundleName"] {
            if let value = bundle?.object(forInfoDictionaryKey: key) as? String { searchNames.append(value) }
        }
        if let alternateNames = bundle?.object(forInfoDictionaryKey: "CFBundleAlternateNames") as? [String] {
            searchNames.append(contentsOf: alternateNames)
        }
        apps[key] = LaunchableApp(
            name: name,
            url: resolvedURL,
            searchNames: Array(Set(searchNames)),
            isExcludedFromSearch: false
        )
    }

    private static func normalize(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: .current)
            .unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }
            .map(String.init).joined()
    }

    private static func score(_ query: String, against candidate: String) -> Int {
        if query == candidate { return 100_000 }
        if candidate.hasPrefix(query) { return 80_000 - candidate.count }
        if candidate.contains(query) { return 70_000 - candidate.count }
        if let subsequence = subsequenceScore(query, candidate) { return 50_000 + subsequence }
        // This makes short transpositions, omissions, and substitutions useful (dscird → discord).
        let distance = levenshtein(query, candidate)
        return max(0, 10_000 - distance * 1_000 - abs(query.count - candidate.count) * 100)
    }

    private static func subsequenceScore(_ needle: String, _ haystack: String) -> Int? {
        var index = haystack.startIndex
        var gaps = 0
        for char in needle {
            guard let found = haystack[index...].firstIndex(of: char) else { return nil }
            gaps += haystack.distance(from: index, to: found)
            index = haystack.index(after: found)
        }
        return 10_000 - gaps
    }

    private static func levenshtein(_ left: String, _ right: String) -> Int {
        let a = Array(left), b = Array(right)
        var row = Array(0...b.count)
        for (i, x) in a.enumerated() {
            var next = [i + 1]
            for (j, y) in b.enumerated() {
                next.append(min(next[j] + 1, row[j + 1] + 1, row[j] + (x == y ? 0 : 1)))
            }
            row = next
        }
        return row[b.count]
    }
}
