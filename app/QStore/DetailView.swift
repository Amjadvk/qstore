import SwiftUI

/// What the author of an app can do to it, and nobody else can.
///
/// Shown only to whoever the store credited with publishing it. That is a guard
/// against mistakes rather than an attack - anyone who can push could edit the
/// registry by hand - but it means taking down a wrong upload is something its
/// author does themselves in a few seconds, instead of a favour they have to ask
/// the maintainer for.
struct OwnerMenu: View {
    let app: StoreApp
    @ObservedObject var model: StoreModel
    @State private var removing = false
    @State private var problem: String?

    var body: some View {
        Menu {
            Button("Remove \(app.name) from the Store…", role: .destructive) {
                confirmAndRemove()
            }
        } label: {
            Image(systemName: removing ? "hourglass" : "ellipsis.circle")
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .disabled(removing)
        .help("You published this app")
        .alert("Could not remove it",
               isPresented: .init(get: { problem != nil },
                                  set: { if !$0 { problem = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(problem ?? "") }
    }

    private func confirmAndRemove() {
        let alert = NSAlert()
        alert.alertStyle = .warning
        alert.messageText = "Remove \(app.name) from the store?"
        alert.informativeText =
            "It stops being listed and stops receiving updates. Anyone who "
            + "already installed it keeps their copy.\n\nThe release stays in the "
            + "repository's history, so this can be undone."
        alert.addButton(withTitle: "Remove")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }

        guard let repo = PublishModel.repoPath else {
            problem = "QStore needs its checkout to remove an app, and none is "
                + "recorded on this Mac. Open Publish to set one up."
            return
        }

        removing = true
        Task {
            // Same reason publishing syncs first: the tools only move on a pull,
            // and `unpublish` is new enough that an older checkout lacks it.
            _ = await PublishModel.syncCheckout(repo: repo)
            _ = await PublishModel.capture(
                repo: repo, args: ["unpublish", app.id, "--yes"])
            await MainActor.run { removing = false }
            await model.load()
        }
    }
}

/// Passing an app to a colleague: a link to its page in the store.
///
/// A link rather than the .zip itself. The page is the thing that keeps working -
/// it always offers the current version, installs without the quarantine detour,
/// and a file mailed around goes stale the moment the author ships again.
///
/// Copy Link sits above Share because the answer is nearly always "paste it into
/// a chat", and macOS share sheets do not offer Copy for a URL.
struct ShareControl: View {
    let app: StoreApp
    @State private var anchor: NSView?
    @State private var copied = false

    private var link: URL? { URL(string: "\(storeBaseURL)/#\(app.id)") }

    var body: some View {
        Menu {
            Button(copied ? "Copied" : "Copy Link") { copy() }
            Button("Share…") { present() }
        } label: {
            Image(systemName: copied ? "checkmark" : "square.and.arrow.up")
        }
        .menuStyle(.borderlessButton)
        .menuIndicator(.hidden)
        .fixedSize()
        .help("Share \(app.name)")
        .background(ViewAnchor { anchor = $0 })
    }

    private func copy() {
        guard let link else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(link.absoluteString, forType: .string)
        copied = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.6) { copied = false }
    }

    private func present() {
        guard let link, let anchor else { return }
        let picker = NSSharingServicePicker(items: [link])
        picker.show(relativeTo: anchor.bounds, of: anchor, preferredEdge: .maxY)
    }
}

/// Gives AppKit a view to hang the share sheet off. NSSharingServicePicker needs
/// a real NSView to point at, and SwiftUI does not hand one out.
private struct ViewAnchor: NSViewRepresentable {
    let onMake: (NSView) -> Void
    func makeNSView(context: Context) -> NSView {
        let view = NSView()
        DispatchQueue.main.async { onMake(view) }
        return view
    }
    func updateNSView(_ nsView: NSView, context: Context) {}
}

/// Everything the web store shows on an app's page: description, facts and the
/// full release history with notes. Without this the app was a list of Install
/// buttons with no way to find out what anything does.
struct DetailView: View {
    let app: StoreApp
    @ObservedObject var model: StoreModel

    private var state: InstallState { model.states[app.id] ?? .notInstalled }

    var body: some View {
        VStack(spacing: 0) {
            header
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    if !app.description.isEmpty,
                       app.description.trimmingCharacters(in: .whitespacesAndNewlines)
                        != app.tagline.trimmingCharacters(in: .whitespacesAndNewlines) {
                        section("About") {
                            ForEach(paragraphs(app.description), id: \.self) { para in
                                Text(para)
                                    .font(.system(size: 13))
                                    .foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                        }
                    }
                    section("Details") { facts }
                    section("Version history") { history }
                }
                .padding(20)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private var header: some View {
        HStack(alignment: .top, spacing: 14) {
            AppIcon(app: app, size: 60)
            VStack(alignment: .leading, spacing: 3) {
                Text(app.name).font(.system(size: 19, weight: .semibold))
                Text(app.tagline).font(.system(size: 13)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            // Only the person the store credited can take an app down, so nobody
            // has to ask the maintainer to undo their own mistake.
            if publishedByMe(app) {
                OwnerMenu(app: app, model: model)
            }
            ShareControl(app: app)
            action
        }
        .padding(20)
    }

    @ViewBuilder private var action: some View {
        switch state {
        case .working(let label):
            VStack(spacing: 3) {
                ProgressView(value: model.progress[app.id] ?? 0)
                    .progressViewStyle(.linear).frame(width: 92)
                Text(label).font(.system(size: 10)).foregroundStyle(.secondary)
            }
        case .notInstalled:
            Button("Install") { model.install(app) }.buttonStyle(.borderedProminent)
        case .updateAvailable:
            HStack(spacing: 6) {
                Button("Uninstall") { model.uninstall(app) }
                    .buttonStyle(.bordered)
                Button("Update") { model.install(app) }
                    .buttonStyle(.borderedProminent)
            }
        case .upToDate:
            HStack(spacing: 6) {
                Button("Uninstall") { model.uninstall(app) }
                    .buttonStyle(.bordered)
                Button("Open") { model.reveal(app) }
                    .buttonStyle(.borderedProminent)
            }
        case .failed:
            Button("Retry") { model.install(app) }.buttonStyle(.bordered)
        }
    }

    private var facts: some View {
        let rows: [(String, String)] = {
            var r = [("Version", "\(app.latest.version) (\(app.latest.build))"),
                     ("Size", app.latest.sizeHuman),
                     ("Updated", shortDate(app.latest.date)),
                     ("Published by", app.author.isEmpty
                        ? (app.latest.publishedBy ?? "—") : app.author)]
            if let min = app.latest.minimumSystemVersion, !min.isEmpty {
                r.append(("Requires", "macOS \(min)+"))
            }
            if let installed = installedVersion(appId: app.id, bundleName: app.name,
                                                bundleId: app.bundleId,
                                                installRoot: model.installRoot) {
                r.append(("Installed", installed))
            }
            let downloads = model.downloads(for: app)
            if downloads > 0 {
                r.append(("Downloads", "\(downloads)"))
            }
            return r
        }()
        return LazyVGrid(columns: [GridItem(.adaptive(minimum: 140), alignment: .leading)],
                         alignment: .leading, spacing: 14) {
            ForEach(rows, id: \.0) { row in
                VStack(alignment: .leading, spacing: 2) {
                    Text(row.0.uppercased())
                        .font(.system(size: 9.5, weight: .semibold))
                        .tracking(0.8)
                        .foregroundStyle(.tertiary)
                    Text(row.1).font(.system(size: 13))
                }
            }
        }
    }

    private var history: some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(app.releases.enumerated()), id: \.offset) { index, release in
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 8) {
                        Text(release.version).font(.system(size: 13, weight: .semibold))
                        Text(shortDate(release.date) +
                             (release.publishedBy.map { " · \($0)" } ?? ""))
                            .font(.system(size: 11)).foregroundStyle(.tertiary)
                    }
                    if let notes = release.notes, !notes.isEmpty {
                        ForEach(paragraphs(notes), id: \.self) { para in
                            Text(para).font(.system(size: 12.5))
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                .padding(.vertical, 10)
                if index < app.releases.count - 1 { Divider() }
            }
        }
    }

    @ViewBuilder
    private func section<Content: View>(_ title: String,
                                       @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title.uppercased())
                .font(.system(size: 9.5, weight: .semibold))
                .tracking(0.8)
                .foregroundStyle(.tertiary)
            content()
        }
    }

    private func paragraphs(_ text: String) -> [String] {
        text.components(separatedBy: "\n\n")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
    }

    private func shortDate(_ iso: String) -> String {
        let parser = ISO8601DateFormatter()
        parser.formatOptions = [.withInternetDateTime]
        guard let date = parser.date(from: iso) else { return iso }
        let out = DateFormatter()
        out.dateStyle = .medium
        return out.string(from: date)
    }
}
