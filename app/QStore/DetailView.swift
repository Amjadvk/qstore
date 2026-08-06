import SwiftUI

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
