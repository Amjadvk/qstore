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
    /// Used to tell whose apps these are, so the publish panel offers you your
    /// own rather than a colleague's, whose project folder you do not have.
    var authorEmail: String?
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

/// Source folders recorded on this Mac, in local-sources.json in the checkout.
///
/// Not in the registry and not committed: a source path is true on exactly one
/// machine, and putting it in the shared registry is what showed everyone apps
/// whose folder belongs to a colleague.
enum LocalSources {
    static func path(repo: String) -> String {
        (repo as NSString).appendingPathComponent("local-sources.json")
    }

    static func load(repo: String) -> [String: [String: String]] {
        guard let data = FileManager.default.contents(atPath: path(repo: repo)),
              let raw = try? JSONSerialization.jsonObject(with: data)
                as? [String: [String: String]] else { return [:] }
        return raw
    }

    /// Work out an app's project folder from the bundle someone just published,
    /// and remember it. Nobody is asked anything.
    ///
    /// The path already says where the project is: a bundle at
    /// ~/My Apps/Cadence/build/Cadence.app was built by ~/My Apps/Cadence. So the
    /// act of publishing teaches the store what a folder picker was asking for -
    /// and a picker does not scale, because it makes every person answer, for
    /// every app, a question their own filesystem already answered.
    ///
    /// Only records when a build.sh is found, because that is what can rebuild the
    /// app later. That also rules out the paths that are not projects: dragging
    /// from /Applications or Xcode's DerivedData finds no build script and teaches
    /// nothing, which is the correct outcome rather than a special case.
    @discardableResult
    static func learn(repo: String, appId: String, bundlePath: String) -> Bool {
        let fm = FileManager.default
        var folder = (bundlePath as NSString).deletingLastPathComponent

        // Up a few levels at most: build/, .build/release/, dist/ and similar. Any
        // further and a stray build.sh in a parent folder starts looking like this
        // app's project.
        for _ in 0..<4 {
            if fm.fileExists(atPath: (folder as NSString)
                                .appendingPathComponent("build.sh")) {
                var all = load(repo: repo)
                // Record where the bundle sits relative to the project, not just
                // the project. Without it the CLI has to guess by globbing for
                // *.app and takes the first alphabetically, which is the wrong
                // one as soon as a project builds more than one bundle.
                var entry = ["path": folder, "build": "./build.sh"]
                if bundlePath.hasPrefix(folder + "/") {
                    entry["bundle"] = String(bundlePath.dropFirst(folder.count + 1))
                }
                all[appId] = entry
                guard let data = try? JSONSerialization.data(withJSONObject: all,
                                                            options: [.prettyPrinted])
                else { return false }
                try? data.write(to: URL(fileURLWithPath: path(repo: repo)))
                return true
            }
            let up = (folder as NSString).deletingLastPathComponent
            if up == folder || up == "/" { break }
            folder = up
        }
        return false
    }
}

/// Where QStore put an app, remembered at install time.
///
/// Exact, so it beats any amount of searching: no identifier to match and no
/// filename to guess. Only covers apps installed through QStore, which is why
/// the search below still exists.
enum InstallRecord {
    private static func key(_ appId: String) -> String { "QStoreInstalledPath.\(appId)" }

    static func remember(_ appId: String, path: String) {
        UserDefaults.standard.set(path, forKey: key(appId))
    }

    static func forget(_ appId: String) {
        UserDefaults.standard.removeObject(forKey: key(appId))
    }

    /// The remembered path, if it is still there. A user can move or delete an
    /// app behind our back, so this is a hint and never the last word.
    static func path(_ appId: String) -> String? {
        guard let path = UserDefaults.standard.string(forKey: key(appId)),
              FileManager.default.fileExists(atPath: path) else { return nil }
        return path
    }
}

/// Where an app is installed, if it is. Matches on bundle identifier and only
/// falls back to the display name.
///
/// Guessing the filename from the display name was wrong: "Claude Track" ships
/// as ClaudeTrack.app, so the store never saw it, offered Install forever and
/// showed no way to remove it. Nothing obliges a bundle's filename to match the
/// name shown in the store, so the identifier is the only reliable key.
func installedBundle(appId: String? = nil, named bundleName: String,
                     bundleId: String?, installRoot: String) -> String? {
    let fm = FileManager.default

    // 1. What we recorded when we installed it. Exact.
    if let appId, let remembered = InstallRecord.path(appId) { return remembered }

    // 2. Search by identifier. Covers apps installed before we recorded paths,
    //    installed by the terminal command, or moved by the user.
    if let wanted = bundleId, !wanted.isEmpty {
        for root in searchRoots(installRoot: installRoot) {
            guard let entries = try? fm.contentsOfDirectory(atPath: root) else { continue }
            for entry in entries where entry.hasSuffix(".app") {
                let path = (root as NSString).appendingPathComponent(entry)
                let plist = (path as NSString).appendingPathComponent("Contents/Info.plist")
                guard let dict = NSDictionary(contentsOfFile: plist),
                      let found = dict["CFBundleIdentifier"] as? String,
                      found == wanted else { continue }
                return path
            }
        }
    }

    // 3. Last resort, for a registry entry with no bundleId at all.
    for root in searchRoots(installRoot: installRoot) {
        let path = (root as NSString).appendingPathComponent("\(bundleName).app")
        if fm.fileExists(atPath: path) { return path }
    }
    return nil
}

/// Where to look for an installed app: the store's own folder first, then the
/// per-user Applications folder, then one level down inside each - apps get
/// tidied into /Applications/Utilities and similar, and an app filed away is
/// still installed.
private func searchRoots(installRoot: String) -> [String] {
    let fm = FileManager.default
    var roots = [installRoot]
    let home = (NSHomeDirectory() as NSString).appendingPathComponent("Applications")
    if home != installRoot { roots.append(home) }

    // Snapshot first: the loop appends to `roots`, and descending into folders it
    // just added would walk the whole disk.
    for root in roots.map({ $0 }) {
        guard let entries = try? fm.contentsOfDirectory(atPath: root) else { continue }
        for entry in entries where !entry.hasSuffix(".app") && !entry.hasPrefix(".") {
            let sub = (root as NSString).appendingPathComponent(entry)
            var isDir: ObjCBool = false
            if fm.fileExists(atPath: sub, isDirectory: &isDir), isDir.boolValue {
                roots.append(sub)
            }
        }
    }
    return roots
}

/// Reads the version of an already-installed copy, so the button can say
/// Install / Update / Open rather than always saying Install.
func installedVersion(appId: String? = nil, bundleName: String,
                      bundleId: String? = nil,
                      installRoot: String) -> String? {
    guard let path = installedBundle(appId: appId, named: bundleName,
                                     bundleId: bundleId,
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
