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

extension StoreApp {
    /// When this app first appeared in the store, as an ISO-8601 string.
    ///
    /// Taken as the earliest release rather than the last element of the list,
    /// because the registry keeps releases oldest-first and the catalog flips
    /// them - depending on the order would put the answer one end or the other
    /// depending on which file you happened to be reading. The dates are all
    /// ISO-8601 in UTC, so comparing them as strings is comparing them as dates.
    var addedDate: String { releases.map(\.date).min() ?? latest.date }
}

/// Which apps this person has already opened.
///
/// Behind the New tag. Seeded with everything in the catalog the first time the
/// store loads, so a fresh install does not open with twelve apps all shouting
/// New - the tag means "this appeared since you last looked", and on day one
/// nothing has.
enum SeenApps {
    private static let key = "QStoreSeenApps"

    /// False until the first catalog has been seen. Distinct from "the set is
    /// empty", which is also what someone who has opened nothing looks like.
    static var hasSeeded: Bool {
        UserDefaults.standard.object(forKey: key) != nil
    }

    static func load() -> Set<String> {
        Set(UserDefaults.standard.stringArray(forKey: key) ?? [])
    }

    static func save(_ ids: Set<String>) {
        UserDefaults.standard.set(Array(ids), forKey: key)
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
/// The next version up, carrying at nine: 2.9 -> 3.0, 1.2 -> 1.3.
///
/// The same rule as the CLI's next_version, and it has to stay the same rule:
/// this is only the number the app *offers*, while the CLI picks the number it
/// actually publishes. Without the carry, App Management sat there promising
/// 2.9 -> 2.10 for a release that was always going to come out as 3.0 - and
/// anyone who accepted the offer by typing it into the Version field got 2.10
/// for real.
func nextVersion(_ current: String) -> String {
    var parts = current.split(separator: ".").map { Int($0.filter(\.isNumber)) ?? 0 }
    guard !parts.isEmpty else { return current + ".1" }

    var i = parts.count - 1
    parts[i] += 1
    while i > 0 && parts[i] > 9 {
        parts[i] = 0
        i -= 1
        parts[i] += 1
    }
    return parts.map(String.init).joined(separator: ".")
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


/// This Mac's git identity, which is how the store credits whoever publishes.
///
/// Read from git rather than a qstore subcommand, so it cannot go missing when
/// the checkout is older than the app.
enum GitIdentity {
    /// Cached behind a trivially-initialised global, deliberately.
    ///
    /// Reading this used to *be* the global's initialiser, which ran `git config`
    /// through Process.waitUntilExit(). On the main thread that pumps the run
    /// loop, SwiftUI re-renders mid-initialisation, re-enters the same global,
    /// and Swift traps on a recursive dispatch_once - so opening the publish
    /// panel killed the app. Nothing runs while this global is being set up now;
    /// the worst a re-entrant read can do is compute the value twice.
    private static var cached: (name: String, email: String)?

    /// Never does any work. Reading this happens inside SwiftUI body evaluation,
    /// and the previous version shelled out to `git config` there: Process's
    /// waitUntilExit pumps the run loop, SwiftUI re-enters its own layout pass,
    /// and the stack allocator is corrupted mid-flight - a SIGSEGV inside
    /// StackLayout.makeChildren with no line of ours on the stack. Priming is
    /// done once at launch instead, where nothing is being laid out.
    static var current: (name: String, email: String) { cached ?? ("", "") }

    /// Called at launch, before any view exists.
    static func prime() { if cached == nil { cached = load() } }

    /// Re-read after someone changes how they are credited, so the panel shows
    /// the new name without needing a relaunch.
    static func reload() { cached = load() }

    static func save(name: String, email: String) {
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let e = email.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !n.isEmpty else { return }
        func set(_ key: String, _ value: String) {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/git")
            p.arguments = ["config", "--global", key, value]
            try? p.run()
            p.waitUntilExit()
        }
        set("user.name", n)
        if !e.isEmpty { set("user.email", e) }
        reload()
    }

    private static func load() -> (name: String, email: String) {
        func config(_ key: String) -> String {
            let p = Process()
            p.executableURL = URL(fileURLWithPath: "/usr/bin/git")
            p.arguments = ["config", "--get", key]
            let pipe = Pipe()
            p.standardOutput = pipe
            p.standardError = FileHandle.nullDevice
            do { try p.run() } catch { return "" }
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            p.waitUntilExit()
            return (String(data: data, encoding: .utf8) ?? "")
                .trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return (config("user.name"), config("user.email"))
    }
}

/// Whether the person at this keyboard published this app. Matched on the git
/// identity the store credited it to - the same test the CLI makes before it
/// will remove anything.
func publishedByMe(_ app: StoreApp) -> Bool {
    let me = GitIdentity.current
    if !me.email.isEmpty, let mail = app.authorEmail, !mail.isEmpty,
       mail.compare(me.email, options: .caseInsensitive) == .orderedSame {
        return true
    }
    return !me.name.isEmpty && !app.author.isEmpty
        && app.author.compare(me.name, options: .caseInsensitive) == .orderedSame
}

/// One line of a changelog, once its Markdown has been read.
///
/// A deliberately small subset: headings, bullets and paragraphs. That is what
/// people actually write in a CHANGELOG.md, and anything more would mean
/// carrying a Markdown parser to render four lines of release notes.
enum NoteBlock {
    case heading(String)
    case bullet(String)
    case paragraph(String)

    static func parse(_ source: String) -> [NoteBlock] {
        var blocks: [NoteBlock] = []
        var paragraph: [String] = []

        func flush() {
            let joined = paragraph.joined(separator: " ")
                .trimmingCharacters(in: .whitespaces)
            if !joined.isEmpty { blocks.append(.paragraph(joined)) }
            paragraph = []
        }

        for raw in source.components(separatedBy: "\n") {
            let line = raw.trimmingCharacters(in: .whitespaces)
            if line.isEmpty { flush(); continue }

            if line.hasPrefix("#") {
                flush()
                let title = line.drop { $0 == "#" }.trimmingCharacters(in: .whitespaces)
                if !title.isEmpty { blocks.append(.heading(inline(title))) }
                continue
            }

            // "- x", "* x", "• x", and the hyphen-with-no-space people write too.
            if let first = line.first, "-*•".contains(first) {
                let body = line.dropFirst().trimmingCharacters(in: .whitespaces)
                if !body.isEmpty {
                    flush()
                    blocks.append(.bullet(inline(body)))
                    continue
                }
            }

            paragraph.append(line)
        }
        flush()
        return blocks
    }

    /// Markers that would otherwise be read aloud as punctuation.
    private static func inline(_ value: String) -> String {
        value.replacingOccurrences(of: "**", with: "")
             .replacingOccurrences(of: "`", with: "")
    }
}
