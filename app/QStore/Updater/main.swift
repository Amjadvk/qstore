import Foundation
import AppKit
import UserNotifications

// QStore Updater - the part that runs all the time.
//
// A separate process rather than a mode of the store, because the two want
// opposite things from macOS. The store is an ordinary app: Dock icon, menu bar,
// windows. This wants none of that, and switching one app between the two
// (setActivationPolicy) proved unreliable - the store's window survived the
// switch, then disappeared the next time focus changed.
//
// So: LSUIElement, no Dock icon, no menu bar, nothing in the app switcher, no
// windows at all. It wakes up, compares the catalog against what is installed,
// and posts a notification. Clicking that hands off to the store over its URL
// scheme.
//
// Polling, not push: real push needs APNs and a paid Apple account, which is the
// one thing this whole store exists to avoid.

let storeBaseURL = Bundle.main.object(forInfoDictionaryKey: "QStoreBaseURL")
    as? String ?? "https://qstore.pages.dev"

/// Shared with the store, which writes it when someone turns notifications on.
let defaults = UserDefaults(suiteName: "com.qburst.qstore") ?? .standard

struct Catalog: Decodable {
    struct Store: Decodable { var installRoot: String }
    struct Release: Decodable { var version: String }
    struct App: Decodable {
        var id: String
        var name: String
        var tagline: String
        var bundleId: String?
        var latest: Release
    }
    var store: Store
    var apps: [App]
}

/// Finds an installed copy by bundle identifier, the same way the store does -
/// a filename is free to differ from the name shown in the store.
func installedVersion(bundleId: String?, name: String, root: String) -> String? {
    let fm = FileManager.default
    var roots = [root, (NSHomeDirectory() as NSString).appendingPathComponent("Applications")]
    for base in roots where fm.fileExists(atPath: base) {
        guard let entries = try? fm.contentsOfDirectory(atPath: base) else { continue }
        for entry in entries where !entry.hasSuffix(".app") && !entry.hasPrefix(".") {
            let sub = (base as NSString).appendingPathComponent(entry)
            var isDir: ObjCBool = false
            if fm.fileExists(atPath: sub, isDirectory: &isDir), isDir.boolValue {
                roots.append(sub)
            }
        }
    }
    for base in roots {
        guard let entries = try? fm.contentsOfDirectory(atPath: base) else { continue }
        for entry in entries where entry.hasSuffix(".app") {
            let path = (base as NSString).appendingPathComponent(entry)
            let plist = (path as NSString).appendingPathComponent("Contents/Info.plist")
            guard let info = NSDictionary(contentsOfFile: plist) else { continue }
            let matches = (bundleId.map { $0 == info["CFBundleIdentifier"] as? String } ?? false)
                || entry == "\(name).app"
            if matches {
                return info["CFBundleShortVersionString"] as? String
            }
        }
    }
    return nil
}

func versionIsNewer(_ candidate: String, than current: String) -> Bool {
    let a = candidate.split(separator: ".").map { Int($0.filter(\.isNumber)) ?? 0 }
    let b = current.split(separator: ".").map { Int($0.filter(\.isNumber)) ?? 0 }
    for i in 0..<max(a.count, b.count) {
        let x = i < a.count ? a[i] : 0, y = i < b.count ? b[i] : 0
        if x != y { return x > y }
    }
    return false
}

final class Watcher: NSObject, NSApplicationDelegate, UNUserNotificationCenterDelegate {
    /// Every half hour. The catalog is a few tens of KB, so this is about not
    /// being silly rather than about load.
    let interval: TimeInterval = 30 * 60

    func applicationDidFinishLaunching(_ notification: Notification) {
        UNUserNotificationCenter.current().delegate = self

        // Asked for here, by the process that actually posts them. Notification
        // authorization is granted per bundle identifier, so the store asking on
        // this helper's behalf granted permission to the wrong app.
        UNUserNotificationCenter.current()
            .requestAuthorization(options: [.alert, .sound]) { _, _ in }
        Timer.scheduledTimer(withTimeInterval: interval, repeats: true) { _ in
            Task { await self.check() }
        }
        // A Mac that was asleep is the one most likely to have missed a release.
        NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification, object: nil, queue: .main
        ) { _ in Task { await self.check() } }

        Task { await check() }
    }

    /// Versions already mentioned, so the same release is never announced twice.
    var announced: [String: String] {
        get { defaults.dictionary(forKey: "QStoreAnnounced") as? [String: String] ?? [:] }
        set { defaults.set(newValue, forKey: "QStoreAnnounced") }
    }

    func check() async {
        // Someone may have turned this off since login; stop rather than nag.
        guard defaults.bool(forKey: "QStoreBackgroundChecks") else { return }

        let stamp = Int(Date().timeIntervalSince1970)
        guard let url = URL(string: "\(storeBaseURL)/catalog.json?t=\(stamp)") else { return }
        var request = URLRequest(url: url)
        request.cachePolicy = .reloadIgnoringLocalCacheData
        guard let (data, _) = try? await URLSession.shared.data(for: request),
              let catalog = try? JSONDecoder().decode(Catalog.self, from: data)
        else { return }

        var seen = announced
        var count = 0

        for app in catalog.apps {
            guard let installed = installedVersion(bundleId: app.bundleId,
                                                   name: app.name,
                                                   root: catalog.store.installRoot)
            else {
                // Not installed. Remember the version anyway, so installing it
                // later does not immediately announce what you just installed.
                seen[app.id] = app.latest.version
                continue
            }
            let latest = app.latest.version
            if versionIsNewer(latest, than: installed), seen[app.id] != latest {
                seen[app.id] = latest
                count += 1
                notify(id: app.id,
                       title: "\(app.name) \(latest) is available",
                       body: "You have \(installed). Click to open QStore.")
            }
        }
        announced = seen
    }

    func notify(id: String, title: String, body: String) {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.userInfo = ["appId": id]
        content.sound = .default
        UNUserNotificationCenter.current().add(
            UNNotificationRequest(identifier: "qstore.\(id).\(title)",
                                  content: content, trigger: nil))
    }

    /// Clicking a notification should land on the app it is about.
    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                didReceive response: UNNotificationResponse) async {
        let appId = response.notification.request.content.userInfo["appId"] as? String
        let target = appId.flatMap { URL(string: "qstore://install/\($0)") }
            ?? URL(string: "qstore://")!
        await MainActor.run { NSWorkspace.shared.open(target) }
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter,
                                willPresent notification: UNNotification)
        async -> UNNotificationPresentationOptions { [.banner, .sound] }
}

@main
enum Updater {
    static func main() {
        let app = NSApplication.shared
        let watcher = Watcher()
        app.delegate = watcher
        // .accessory rather than .prohibited: it still needs to post
        // notifications and open the store, it just owns no screen furniture.
        app.setActivationPolicy(.accessory)
        // Held so the delegate is not released the moment main() returns to run().
        objc_setAssociatedObject(app, "watcher", watcher, .OBJC_ASSOCIATION_RETAIN)
        app.run()
    }
}
