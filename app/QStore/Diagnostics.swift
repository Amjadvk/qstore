import SwiftUI
import AppKit

private func squashed(_ s: String) -> String {
    s.replacingOccurrences(of: " ", with: "").lowercased()
}

/// Everything needed to work out why the store behaves differently on one Mac:
/// what it looked for, where it looked, and what it found.
@MainActor
func diagnosticsReport() -> String {
    var out: [String] = []
    let fm = FileManager.default
    let mine = Bundle.main
    out.append("QStore \(mine.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "?")"
               + " (build \(mine.object(forInfoDictionaryKey: "CFBundleVersion") as? String ?? "?"))")
    out.append("store: \(storeBaseURL)")
    out.append("macOS: \(ProcessInfo.processInfo.operatingSystemVersionString)")

    let repo = PublishModel.repoPath ?? "(not set)"
    out.append("checkout: \(repo)")
    if repo != "(not set)" {
        out.append("  usable: \(PublishModel.looksLikeRepo(repo))")
        let head = (repo as NSString).appendingPathComponent(".git/HEAD")
        if let h = try? String(contentsOfFile: head, encoding: .utf8) {
            out.append("  git HEAD: \(h.trimmingCharacters(in: .whitespacesAndNewlines))")
        }
        let local = LocalSources.load(repo: repo)
        out.append("  local-sources.json: "
                   + (local.isEmpty ? "empty or missing"
                      : local.map { "\($0.key)=\($0.value["path"] ?? "?")" }
                        .sorted().joined(separator: ", ")))
    }

    // Reported because a screen capture of the window does not show the title
    // bar's real appearance, so this is the only way to tell whether the chrome
    // survived an app switch.
    if let w = NSApp.windows.first(where: { $0.canBecomeMain }) {
        out.append("window: fullSizeContent="
                   + "\(w.styleMask.contains(.fullSizeContentView))"
                   + " transparentTitlebar=\(w.titlebarAppearsTransparent)"
                   + " titleHidden=\(w.titleVisibility == .hidden)")
    }

    out.append("")
    out.append("installRoot: \(installRootForDiagnostics())")
    out.append("apps (store id | expected bundle id | what was found):")
    for app in storeAppsForDiagnostics() {
        let recorded = InstallRecord.path(app.id)
        let found = installedBundle(appId: app.id, named: app.name,
                                    bundleId: app.bundleId,
                                    installRoot: installRootForDiagnostics())
        var line = "  \(app.id) | \(app.bundleId ?? "(none)") | "
        line += found ?? "NOT FOUND"
        if let recorded { line += "  [remembered: \(recorded)]" }
        out.append(line)
    }

    out.append("")
    out.append("bundles present on this Mac with a matching name:")
    for root in ["/Applications",
                 (NSHomeDirectory() as NSString).appendingPathComponent("Applications")] {
        guard let entries = try? fm.contentsOfDirectory(atPath: root) else { continue }
        for entry in entries.sorted() where entry.hasSuffix(".app") {
            let path = (root as NSString).appendingPathComponent(entry)
            let plist = (path as NSString).appendingPathComponent("Contents/Info.plist")
            guard let d = NSDictionary(contentsOfFile: plist),
                  let id = d["CFBundleIdentifier"] as? String,
                  storeAppsForDiagnostics().contains(where: {
                      // Compare with spaces removed. "Claude Track" ships as
                      // ClaudeTrack.app, and an exact match left the one bundle
                      // the report existed to show out of the report.
                      squashed($0.name) == squashed(entry
                          .replacingOccurrences(of: ".app", with: ""))
                      || $0.bundleId == id
                  }) else { continue }
            out.append("  \(entry) | \(id) | v\(d["CFBundleShortVersionString"] as? String ?? "?")")
        }
    }
    return out.joined(separator: "\n")
}

// Set once at launch so the report can be built without plumbing the model in.
@MainActor private var diagnosticsModel: StoreModel?
@MainActor func registerForDiagnostics(_ model: StoreModel) { diagnosticsModel = model }
@MainActor private func storeAppsForDiagnostics() -> [StoreApp] {
    diagnosticsModel?.catalog?.apps ?? []
}
@MainActor private func installRootForDiagnostics() -> String {
    diagnosticsModel?.installRoot ?? "/Applications"
}
