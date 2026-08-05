import Foundation

// MARK: - Catalog, mirroring the JSON qstore build emits.

struct Catalog: Decodable {
    struct Store: Decodable {
        var name: String
        var organization: String
        var signedByLabel: String?
        var tagline: String?
        var baseUrl: String
        var installRoot: String
        /// Where publishers clone from. Used by the setup flow.
        var repository: String?
        /// Apps with a recorded source, so the client can build and release them.
        var releasable: [String]?
    }
    var store: Store
    var apps: [StoreApp]
}

struct StoreApp: Decodable, Identifiable {
    var id: String
    var name: String
    var tagline: String
    var description: String
    var category: String
    var author: String
    /// Used to tell a new app from an update when publishing, the same way the
    /// CLI does. Optional because older catalogs may not carry it.
    var bundleId: String?
    var icon: String?
    /// Downloads from before there was a counter, committed in the registry.
    /// The store shows this plus the live count.
    var downloadSeed: Int?
    var latest: Release
    var releases: [Release]
}

struct Release: Decodable {
    var version: String
    var build: String
    var date: String
    var url: String
    var sha256: String
    var length: Int
    var sizeHuman: String
    var notes: String?
    var publishedBy: String?
    var minimumSystemVersion: String?
}

// MARK: - What the UI needs to know about one row.

enum InstallState: Equatable {
    case notInstalled
    case upToDate(String)
    case updateAvailable(from: String)
    case working(String)
    case failed(String)
}

/// Where an app is installed, if it is. Matches on bundle identifier and only
/// falls back to the display name.
///
/// Guessing the filename from the display name was wrong: "Claude Track" ships
/// as ClaudeTrack.app, so the store never saw it, offered Install forever and
/// showed no way to remove it. Nothing obliges a bundle's filename to match the
/// name shown in the store, so the identifier is the only reliable key.
func installedBundle(named bundleName: String, bundleId: String?,
                     installRoot: String) -> String? {
    let fm = FileManager.default

    if let wanted = bundleId, !wanted.isEmpty,
       let entries = try? fm.contentsOfDirectory(atPath: installRoot) {
        for entry in entries where entry.hasSuffix(".app") {
            let path = (installRoot as NSString).appendingPathComponent(entry)
            let plist = (path as NSString).appendingPathComponent("Contents/Info.plist")
            guard let dict = NSDictionary(contentsOfFile: plist),
                  let found = dict["CFBundleIdentifier"] as? String,
                  found == wanted else { continue }
            return path
        }
    }

    // Older catalogs carry no bundleId, and an app can be installed under its
    // display name, so keep the original lookup as a fallback.
    let path = (installRoot as NSString).appendingPathComponent("\(bundleName).app")
    return fm.fileExists(atPath: path) ? path : nil
}

/// Reads the version of an already-installed copy, so the button can say
/// Install / Update / Open rather than always saying Install.
func installedVersion(bundleName: String, bundleId: String? = nil,
                      installRoot: String) -> String? {
    guard let path = installedBundle(named: bundleName, bundleId: bundleId,
                                     installRoot: installRoot) else { return nil }
    let plist = (path as NSString).appendingPathComponent("Contents/Info.plist")
    guard let dict = NSDictionary(contentsOfFile: plist) else { return nil }
    return dict["CFBundleShortVersionString"] as? String
}

/// Next version up, matching what the CLI would pick: 1.2 -> 1.3, 0.1.1 -> 0.1.2.
func nextVersion(_ current: String) -> String {
    var parts = current.split(separator: ".").map(String.init)
    for i in stride(from: parts.count - 1, through: 0, by: -1) {
        let digits = parts[i].filter(\.isNumber)
        if let value = Int(digits) {
            parts[i] = parts[i].replacingOccurrences(of: digits, with: String(value + 1))
            return parts.joined(separator: ".")
        }
    }
    return current
}

/// Compares dotted-numeric versions without pulling in a dependency.
func versionIsNewer(_ candidate: String, than current: String) -> Bool {
    let a = candidate.split(separator: ".").map { Int($0.filter(\.isNumber)) ?? 0 }
    let b = current.split(separator: ".").map { Int($0.filter(\.isNumber)) ?? 0 }
    for i in 0..<max(a.count, b.count) {
        let x = i < a.count ? a[i] : 0
        let y = i < b.count ? b[i] : 0
        if x != y { return x > y }
    }
    return false
}
