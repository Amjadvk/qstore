import SwiftUI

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
                            richText(app.description)
                        }
                    }
                    section("Details") { facts }
                    section("Version history") { history }
                }
                .padding(20)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        // Opening the page is what clears the New tag.
        .onAppear { model.markSeen(app) }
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
            Button("Install") { model.install(app) }.buttonStyle(PrimaryAction())
        case .updateAvailable:
            HStack(spacing: 6) {
                Button("Uninstall") { model.uninstall(app) }
                    .buttonStyle(DangerAction())
                Button("Update") { model.install(app) }
                    .buttonStyle(PrimaryAction())
            }
        case .upToDate:
            HStack(spacing: 6) {
                Button("Uninstall") { model.uninstall(app) }
                    .buttonStyle(DangerAction())
                Button("Open") { model.reveal(app) }
                    .buttonStyle(NeutralAction())
            }
        case .failed:
            Button("Retry") { model.install(app) }.buttonStyle(NeutralAction())
        }
    }

    private var facts: some View {
        let rows: [(String, String)] = {
            var r = [("Version", app.latest.build == app.latest.version
                        ? app.latest.version
                        : "\(app.latest.version) (\(app.latest.build))"),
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
                        richText(notes)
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

    /// Release notes and descriptions are Markdown - people paste them out of a
    /// CHANGELOG.md. Splitting on blank lines alone printed "- Fixed the thing"
    /// with its hyphen, every bullet run together in one block.
    @ViewBuilder
    private func richText(_ source: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            ForEach(Array(NoteBlock.parse(source).enumerated()), id: \.offset) { _, block in
                switch block {
                case .heading(let value):
                    Text(value)
                        .font(.system(size: 12.5, weight: .semibold))
                        .padding(.top, 3)
                case .paragraph(let value):
                    Text(value)
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                case .bullet(let value):
                    HStack(alignment: .firstTextBaseline, spacing: 7) {
                        Text("•").font(.system(size: 13)).foregroundStyle(.tertiary)
                        Text(value)
                            .font(.system(size: 13))
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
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

/// QStore's own update, offered as a strip rather than a row.
///
/// A store listing itself among the apps it installs is a category error - it is
/// how you got here, not something to browse. What people actually need from it
/// is the one moment there is a newer copy, so that is all this shows, and only
/// then.
struct SelfUpdateBanner: View {
    let app: StoreApp
    @ObservedObject var model: StoreModel

    private var state: InstallState { model.states[app.id] ?? .notInstalled }

    var body: some View {
        HStack(spacing: 13) {
            AppIcon(app: app, size: 34)
            VStack(alignment: .leading, spacing: 1) {
                Text("\(app.name) \(app.latest.version) is available")
                    .font(.system(size: 13, weight: .medium))
                Text(notesSummary)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)

            if case .working(let label) = state {
                VStack(spacing: 3) {
                    ProgressView(value: model.progress[app.id] ?? 0)
                        .progressViewStyle(.linear).frame(width: 92)
                    Text(label).font(.system(size: 10)).foregroundStyle(.secondary)
                }
            } else {
                Button("Update and Restart") { model.install(app) }
                    .buttonStyle(PrimaryAction())
            }
        }
        .padding(13)
        .glassPanel()
    }

    /// The first line of the notes that actually says something.
    ///
    /// Headings are skipped: a changelog that opens with "Fixed" or "Changed"
    /// would otherwise put that single word here, which tells nobody anything.
    private var notesSummary: String {
        for block in NoteBlock.parse(app.latest.notes ?? "") {
            switch block {
            case .bullet(let value), .paragraph(let value):
                return value
            case .heading:
                continue
            }
        }
        return "Update to the latest version."
    }
}
