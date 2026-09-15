import SwiftUI
import AppKit

// The store URL is baked in at build time by build.sh.
let storeBaseURL = Bundle.main.object(forInfoDictionaryKey: "QStoreBaseURL")
    as? String ?? "https://qstore.pages.dev"

@MainActor
final class StoreModel: ObservableObject {
    @Published var catalog: Catalog?
    @Published var query = ""
    @Published var category = "All"
    @Published var loadError: String?
    @Published var states: [String: InstallState] = [:]
    @Published var progress: [String: Double] = [:]
    @Published var counts: [String: Int] = [:]

    var installRoot: String { catalog?.store.installRoot ?? "/Applications" }

    var categories: [String] {
        ["All"] + Set(catalog?.apps.map(\.category) ?? []).sorted()
    }

    /// The client itself, if the catalog carries it. Never shown as a row - it
    /// updates through the banner instead.
    var client: StoreApp? {
        (catalog?.apps ?? []).first { isSelf($0) }
    }

    /// True when the store has a newer copy of itself than the one running.
    var selfUpdate: StoreApp? {
        guard let client,
              let running = Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString")
                as? String,
              versionIsNewer(client.latest.version, than: running) else { return nil }
        return client
    }

    /// Apps this person has opened. Everything else carries the New tag.
    @Published private(set) var seen: Set<String> = SeenApps.load()

    func isNew(_ app: StoreApp) -> Bool { !seen.contains(app.id) }

    /// Opening an app's page is what clears its tag. Called from the page
    /// itself rather than from the row, so every route in counts - the tag
    /// should not survive having been read about.
    func markSeen(_ app: StoreApp) {
        guard !seen.contains(app.id) else { return }
        seen.insert(app.id)
        SeenApps.save(seen)
    }

    /// On the very first catalog, everything counts as already seen.
    private func seedSeenIfNeeded() {
        guard !SeenApps.hasSeeded, let apps = catalog?.apps else { return }
        seen = Set(apps.map(\.id))
        SeenApps.save(seen)
    }

    var visible: [StoreApp] {
        let inCategory = (catalog?.apps ?? [])
            // A store listing itself among the things it installs is a category
            // error: it is how you got here, not something to browse.
            .filter { !isSelf($0) }
            .filter { category == "All" || $0.category == category }
        // Newest app first. The catalog arrives in registry-filename order,
        // which is alphabetical and so buries anything new among apps that have
        // been there for months. Ordered by when an app joined the store rather
        // than by its last release, so the list does not reshuffle every time
        // somebody ships a patch.
        guard !query.isEmpty else {
            return inCategory.sorted {
                $0.addedDate == $1.addedDate ? $0.name < $1.name
                                             : $0.addedDate > $1.addedDate
            }
        }

        // Broken into steps deliberately: as one chained expression the type
        // checker gives up on it.
        let q = query.lowercased()
        var scored: [(app: StoreApp, rank: Int)] = []
        for app in inCategory {
            let rank = Self.relevance(of: app, to: q)
            if rank < Self.noMatch { scored.append((app, rank)) }
        }
        scored.sort { left, right in
            left.rank == right.rank ? left.app.name < right.app.name
                                    : left.rank < right.rank
        }
        return scored.map { $0.app }
    }

    private static let noMatch = 99

    /// How well an app answers the query. Lower is better.
    ///
    /// This used to be a plain filter, so every hit was equal and the results came
    /// back in alphabetical order: typing "W" put Backbeat first, because its
    /// tagline contains "widget", while Workie Talkie sat at the bottom. What you
    /// typed matching the start of a name is worth more than it appearing
    /// somewhere in a sentence.
    private static func relevance(of app: StoreApp, to q: String) -> Int {
        let name = app.name.lowercased()
        if name == q { return 0 }
        if name.hasPrefix(q) { return 1 }
        // The start of any word in the name: "talkie" should find Workie Talkie.
        if name.split(separator: " ").contains(where: { $0.hasPrefix(q) }) { return 2 }
        if name.contains(q) { return 3 }
        if app.tagline.lowercased().contains(q) { return 4 }
        if app.description.lowercased().contains(q) { return 5 }
        if app.category.lowercased().contains(q) { return 6 }
        if app.author.lowercased().contains(q) { return 7 }
        return noMatch
    }

    func load() async {
        // Cache-busted: a stale catalog means a colleague publishes and nobody
        // sees it, which is the most confusing possible failure here.
        let stamp = Int(Date().timeIntervalSince1970)
        guard let url = URL(string: "\(storeBaseURL)/catalog.json?t=\(stamp)") else { return }
        do {
            var request = URLRequest(url: url)
            request.cachePolicy = .reloadIgnoringLocalCacheData
            let (data, _) = try await URLSession.shared.data(for: request)
            let decoded = try JSONDecoder().decode(Catalog.self, from: data)
            catalog = decoded
            loadError = nil
            seedSeenIfNeeded()
            refreshStates()
            await loadCounts()
        } catch {
            loadError = error.localizedDescription
        }
    }

    func refreshStates() {
        guard let apps = catalog?.apps else { return }
        for app in apps {
            if case .working = states[app.id] { continue }
            states[app.id] = state(for: app)
        }
    }

    private func state(for app: StoreApp) -> InstallState {
        guard let current = installedVersion(appId: app.id, bundleName: app.name,
                                            bundleId: app.bundleId,
                                            installRoot: installRoot) else {
            return .notInstalled
        }
        return versionIsNewer(app.latest.version, than: current)
            ? .updateAvailable(from: current)
            : .upToDate(current)
    }

    /// True when the row is this very app, which needs the handoff path.
    func isSelf(_ app: StoreApp) -> Bool {
        guard let mine = Bundle.main.bundleIdentifier else { return false }
        return app.bundleId == mine
    }

    func install(_ app: StoreApp) {
        // Only a first install counts. An update is not a download - that is
        // the entire distinction the counter exists to make - so this asks the
        // disk rather than trusting the button's label.
        if case .notInstalled = state(for: app) {
            reportDownload(app.id)
        }
        if isSelf(app) {
            updateSelf(app)
            return
        }
        performInstall(app)
    }

    /// Fire-and-forget. A count that fails to record must never be something
    /// the person installing an app has to hear about.
    private func reportDownload(_ id: String) {
        counts[id, default: 0] += 1        // shown at once; the store's own
                                           // listing lags a write by ~15s
        guard let url = URL(string: "\(storeBaseURL)/count/\(id)") else { return }
        var request = URLRequest(url: url)
        request.httpMethod = "POST"
        URLSession.shared.dataTask(with: request).resume()
    }

    /// Download counts, keyed by app id. Added to each app's committed seed.
    func loadCounts() async {
        let stamp = Int(Date().timeIntervalSince1970)
        guard let url = URL(string: "\(storeBaseURL)/counts?t=\(stamp)") else { return }
        do {
            var request = URLRequest(url: url)
            request.cachePolicy = .reloadIgnoringLocalCacheData
            let (data, _) = try await URLSession.shared.data(for: request)
            // Merge rather than replace, so an optimistic bump from this
            // session is not undone by a listing that has not caught up.
            for (id, n) in try JSONDecoder().decode([String: Int].self, from: data) {
                counts[id] = max(counts[id] ?? 0, n)
            }
        } catch {
            // No numbers is fine; a broken store is not.
        }
    }

    func downloads(for app: StoreApp) -> Int {
        (app.downloadSeed ?? 0) + (counts[app.id] ?? 0)
    }

    /// Updating the client itself quits and reopens the app, so say so first
    /// rather than having it disappear mid-click.
    private func confirmSelfUpdate(_ app: StoreApp) -> Bool {
        let alert = NSAlert()
        alert.messageText = "Update QStore to \(app.latest.version)?"
        alert.informativeText =
            "QStore will close and reopen itself to finish updating. "
            + "Anything you are in the middle of here will be lost."
        alert.addButton(withTitle: "Update and Reopen")
        alert.addButton(withTitle: "Cancel")
        return alert.runModal() == .alertFirstButtonReturn
    }

    /// Updating the client itself: stage the new copy, hand the swap to a
    /// detached script, then quit so it can finish.
    private func updateSelf(_ app: StoreApp) {
        guard confirmSelfUpdate(app) else { return }
        states[app.id] = .working("Starting…")
        progress[app.id] = 0
        let installer = Installer(installRoot: installRoot)
        Task {
            do {
                let (bundle, root) = try await installer.stage(
                    release: app.latest,
                    progress: { [weak self] value in
                        Task { @MainActor in self?.progress[app.id] = value }
                    },
                    status: { [weak self] text in
                        Task { @MainActor in self?.states[app.id] = .working(text) }
                    })
                let target = URL(fileURLWithPath: Bundle.main.bundlePath)
                states[app.id] = .working("Restarting…")
                try installer.handOffSelfUpdate(staged: bundle, stagedRoot: root,
                                                target: target)
                // Give the helper a moment to start watching, then get out of
                // its way so it can replace this bundle.
                try? await Task.sleep(nanoseconds: 400_000_000)
                NSApp.terminate(nil)
            } catch {
                states[app.id] = .failed(error.localizedDescription)
                progress[app.id] = nil
            }
        }
    }

    private func performInstall(_ app: StoreApp) {
        states[app.id] = .working("Starting…")
        progress[app.id] = 0
        let installer = Installer(installRoot: installRoot)
        Task {
            do {
                let path = try await installer.install(
                    release: app.latest,
                    progress: { [weak self] value in
                        Task { @MainActor in self?.progress[app.id] = value }
                    },
                    status: { [weak self] text in
                        Task { @MainActor in self?.states[app.id] = .working(text) }
                    })
                // Remember exactly where it went, so recognising it later
                // needs no searching and no assumption about its filename.
                InstallRecord.remember(app.id, path: path)
                states[app.id] = .upToDate(app.latest.version)
                progress[app.id] = nil
                NSWorkspace.shared.open(URL(fileURLWithPath: path))
            } catch {
                states[app.id] = .failed(error.localizedDescription)
                progress[app.id] = nil
            }
        }
    }

    /// Move an installed app to the Trash.
    ///
    /// Trash rather than delete: an app can hold documents or licence state, and
    /// there is no undo for rm. This way a mistake is recoverable.
    func uninstall(_ app: StoreApp) {
        // By identifier, not by display name: the bundle on disk is free to be
        // called something else, and removing the wrong path is unforgiving.
        guard let path = installedBundle(appId: app.id, named: app.name,
                                         bundleId: app.bundleId,
                                         installRoot: installRoot) else {
            states[app.id] = .notInstalled
            InstallRecord.forget(app.id)
            return
        }
        let url = URL(fileURLWithPath: path)

        let alert = NSAlert()
        alert.messageText = "Move \(app.name) to the Trash?"
        alert.informativeText =
            "It will be removed from \(installRoot). Its settings and any "
            + "documents it created are left alone, and you can put it back from "
            + "the Trash or reinstall it here."
        alert.addButton(withTitle: "Move to Trash")
        alert.addButton(withTitle: "Cancel")
        guard alert.runModal() == .alertFirstButtonReturn else { return }

        if app.bundleId == Bundle.main.bundleIdentifier {
            let refuse = NSAlert()
            refuse.messageText = "QStore cannot remove itself"
            refuse.informativeText =
                "Quit QStore and drag it from your Applications folder to the "
                + "Trash instead."
            refuse.runModal()
            return
        }

        states[app.id] = .working("Removing…")
        // A running app cannot be moved cleanly out from under itself.
        if let bundleId = app.bundleId, !bundleId.isEmpty {
            _ = try? Process.run(URL(fileURLWithPath: "/usr/bin/osascript"),
                                 arguments: ["-e", "quit app id \"\(bundleId)\""])
            Thread.sleep(forTimeInterval: 1.2)
        }
        do {
            var trashed: NSURL?
            try FileManager.default.trashItem(at: url, resultingItemURL: &trashed)
            InstallRecord.forget(app.id)
            states[app.id] = .notInstalled
        } catch {
            states[app.id] = .failed("Could not remove it: \(error.localizedDescription)")
        }
    }

    func reveal(_ app: StoreApp) {
        guard let path = installedBundle(appId: app.id, named: app.name,
                                         bundleId: app.bundleId,
                                         installRoot: installRoot) else { return }
        NSWorkspace.shared.open(URL(fileURLWithPath: path))
    }

    /// Handles qstore://install/<app-id> so a button on the website can hand off.
    func handle(url: URL) {
        guard url.scheme == "qstore" else { return }
        let parts = url.pathComponents.filter { $0 != "/" }
        let wantsInstall = url.host == "install" || parts.first == "install"
        let appId = url.host == "install" ? parts.first : parts.dropFirst().first
        Task {
            if catalog == nil { await load() }
            guard wantsInstall, let appId,
                  let app = catalog?.apps.first(where: { $0.id == appId }) else { return }
            install(app)
        }
    }
}

// MARK: - Views

struct AppIcon: View {
    let app: StoreApp
    var size: CGFloat = 52

    private var initials: String {
        app.name.split(separator: " ").prefix(2)
            .compactMap { $0.first }.map(String.init).joined().uppercased()
    }
    private var hue: Double {
        var h = 0
        for ch in app.id.unicodeScalars { h = (h * 31 + Int(ch.value)) % 360 }
        return Double(350 + (h % 20)) / 360.0
    }

    var body: some View {
        Group {
            if let icon = app.icon, let url = URL(string: "\(storeBaseURL)/\(icon)") {
                AsyncImage(url: url) { phase in
                    if let image = phase.image {
                        image.resizable().scaledToFill()
                    } else {
                        placeholder
                    }
                }
            } else {
                placeholder
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.26, style: .continuous))
    }

    private var placeholder: some View {
        LinearGradient(
            colors: [Color(hue: hue, saturation: 0.66, brightness: 0.86),
                     Color(hue: hue, saturation: 0.72, brightness: 0.62)],
            startPoint: .topLeading, endPoint: .bottomTrailing)
            .overlay(Text(initials).font(.system(size: size * 0.36, weight: .semibold))
                        .foregroundStyle(.white))
    }
}

/// "New" against an app nobody here has opened yet.
///
/// In the store's red rather than a neutral chip: this is the one thing on a
/// row that is worth interrupting for, and it disappears for good the moment
/// the app's page is opened.
struct NewTag: View {
    var body: some View {
        Text("NEW")
            .font(.system(size: 9, weight: .bold))
            .tracking(0.6)
            .foregroundStyle(.white)
            .padding(.horizontal, 5).padding(.vertical, 2)
            .background(Theme.accent, in: Capsule())
    }
}

struct AppRow: View {
    let app: StoreApp
    @ObservedObject var model: StoreModel
    var onOpen: () -> Void = {}

    private var state: InstallState { model.states[app.id] ?? .notInstalled }

    var body: some View {
        HStack(alignment: .top, spacing: 13) {
            AppIcon(app: app)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(app.name).font(.system(size: 14, weight: .semibold))
                    if model.isNew(app) { NewTag() }
                }
                Text(app.tagline).font(.system(size: 12.5))
                    .foregroundStyle(.secondary).lineLimit(2)
                HStack(spacing: 7) {
                    Text(app.category).font(.system(size: 10.5, weight: .medium))
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(Theme.chipTint,
                                    in: RoundedRectangle(cornerRadius: 4))
                    Text("v\(app.latest.version)").font(.system(size: 11))
                    // Downloads instead of size, matching the website's cards.
                    // Size is in the app's own page, where it is useful.
                    let downloads = model.downloads(for: app)
                    if downloads > 0 {
                        Text(downloads == 1 ? "1 download" : "\(downloads) downloads")
                            .font(.system(size: 11))
                    } else {
                        Text(app.latest.sizeHuman).font(.system(size: 11))
                    }
                }
                .foregroundStyle(.tertiary)
                .padding(.top, 2)

                if case .failed(let message) = state {
                    Text(message).font(.system(size: 11)).foregroundStyle(.red)
                        .fixedSize(horizontal: false, vertical: true).padding(.top, 3)
                }
            }
            Spacer(minLength: 8)
            action
        }
        .padding(14)
        .glassPanel()
        // The whole row opens details; the action button keeps its own hit area.
        .contentShape(Rectangle())
        .onTapGesture { onOpen() }
        .contextMenu {
            if case .notInstalled = state {} else {
                Button("Show in Finder") { model.reveal(app) }
                Divider()
                Button("Move to Trash…") { model.uninstall(app) }
            }
        }
    }

    @ViewBuilder private var action: some View {
        switch state {
        case .working(let label):
            VStack(spacing: 4) {
                ProgressView(value: model.progress[app.id] ?? 0)
                    .progressViewStyle(.linear).frame(width: 84)
                Text(label).font(.system(size: 10)).foregroundStyle(.secondary)
            }
        case .notInstalled:
            Button("Install") { model.install(app) }.buttonStyle(PrimaryAction())
        case .updateAvailable(let from):
            VStack(spacing: 3) {
                Button("Update") { model.install(app) }.buttonStyle(PrimaryAction())
                Text("have \(from)").font(.system(size: 10)).foregroundStyle(.tertiary)
            }
        case .upToDate:
            Button("Open") { model.reveal(app) }.buttonStyle(NeutralAction())
        case .failed:
            Button("Retry") { model.install(app) }.buttonStyle(NeutralAction())
        }
    }
}

struct RootView: View {
    @StateObject var model = StoreModel()
    @State private var selected: StoreApp?
    @State private var showPublish = false
    @State private var showingSplash = true

    var body: some View {
        ZStack {
            Theme.backdrop.ignoresSafeArea()
            content
        }
    }

    private var content: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                if showPublish {
                    // Same shape as the detail screen's header, so leaving works
                    // the same way wherever you are.
                    Button {
                        withAnimation(.easeOut(duration: 0.16)) { showPublish = false }
                    } label: {
                        Label("All apps", systemImage: "chevron.left")
                            .labelStyle(.titleAndIcon)
                    }
                    .buttonStyle(.borderless)
                    .keyboardShortcut(.cancelAction)
                    Text("App Management")
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("Copy diagnostics") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(diagnosticsReport(),
                                                       forType: .string)
                    }
                    .buttonStyle(.borderless)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                } else if let app = selected {
                    // Back sits where a title would, so the way out is the first
                    // thing in reading order.
                    Button {
                        withAnimation(.easeOut(duration: 0.16)) { selected = nil }
                    } label: {
                        Label("All apps", systemImage: "chevron.left")
                            .labelStyle(.titleAndIcon)
                    }
                    .buttonStyle(.borderless)
                    .keyboardShortcut(.cancelAction)
                    Text(app.name)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(.secondary)
                    Spacer()
                } else {
                    Text(model.catalog?.store.name ?? "QStore")
                        .font(.system(size: 16, weight: .semibold))
                    Spacer()
                    // Withheld until the splash clears. SwiftUI focuses the
                    // first text field in a new window, and AppKit draws its focus
                    // ring above the overlay - a blue rectangle hovering over the
                    // logo. Resigning first responder did not hold; not existing
                    // does.
                    if !showingSplash {
                        TextField("Search", text: $model.query)
                            .glassField().frame(width: 190)
                    }
                    Button {
                        Task { await model.load() }
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                    .buttonStyle(NeutralAction())
                    .help("Refresh the catalog")
                    Button {
                        withAnimation(.easeOut(duration: 0.16)) {
                            selected = nil
                            showPublish = true
                        }
                    } label: {
                        // Not "+ Publish": the screen behind it also updates and
                        // removes, and a plus sign promises only the first of the
                        // three.
                        Label("App Management", systemImage: "square.stack")
                    }
                    .buttonStyle(NeutralAction())
                    .help("Publish, update or remove your apps")
                }
            }
            // Extra room at the top: the content now runs under the title bar,
            // so without this the header sits beneath the traffic lights.
            .padding(.horizontal, 16)
            .padding(.top, 34).padding(.bottom, 11)

            if selected == nil, !showPublish, model.categories.count > 2 {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ForEach(model.categories, id: \.self) { name in
                            Button(name) { model.category = name }
                                .buttonStyle(.borderless)
                                // Stated, not inherited: the window's accent
                                // tint painted every chip's label red, so all
                                // four read as selected at once.
                                .foregroundStyle(model.category == name
                                                 ? Color.white
                                                 : Color.white.opacity(0.62))
                                .padding(.horizontal, 10).padding(.vertical, 4)
                                .background(model.category == name
                                            ? Theme.accent.opacity(0.30)
                                            : Theme.chipTint,
                                            in: Capsule())
                                .font(.system(size: 12, weight: .medium))
                        }
                    }
                    .padding(.horizontal, 16)
                }
                .padding(.bottom, 10)
            }

            Divider()

            if showPublish {
                PublishView(store: model) {
                    withAnimation(.easeOut(duration: 0.16)) { showPublish = false }
                }
                .transition(.opacity)
            } else if let app = selected {
                DetailView(app: app, model: model)
                    .transition(.opacity)
            } else {
            ScrollView {
                if let error = model.loadError {
                    VStack(spacing: 8) {
                        Text("Could not reach the store").font(.headline)
                        Text(error).font(.system(size: 12))
                            .foregroundStyle(.secondary).multilineTextAlignment(.center)
                        Button("Try again") { Task { await model.load() } }
                    }
                    .padding(40)
                } else if model.catalog == nil {
                    ProgressView().padding(40)
                } else if model.visible.isEmpty {
                    Text(model.query.isEmpty ? "No apps yet."
                                             : "Nothing matches “\(model.query)”.")
                        .foregroundStyle(.secondary).padding(40)
                } else {
                    LazyVStack(spacing: 10) {
                        if let update = model.selfUpdate {
                            SelfUpdateBanner(app: update, model: model)
                        }
                        ForEach(model.visible) { app in
                            AppRow(app: app, model: model) {
                                withAnimation(.easeOut(duration: 0.18)) { selected = app }
                            }
                        }
                    }
                    .padding(16)
                }
            }
            }

            Divider()
            Text(model.catalog?.store.signedByLabel.map { "Apps here are signed by \($0)" }
                 ?? "")
                .font(.system(size: 11)).foregroundStyle(.tertiary)
                .padding(.vertical, 8)
        }
        .frame(minWidth: 520, minHeight: 460)
        .background(WindowChrome())
        // Over the top of everything, so the first thing anyone sees is the mark
        // rather than an empty grid waiting on the catalog.
        .overlay {
            if showingSplash { SplashView().transition(.opacity) }
        }
        .task {
            // Half a second: enough to read as deliberate, not enough to be
            // waiting for.
            try? await Task.sleep(nanoseconds: 500_000_000)
            withAnimation(.easeOut(duration: 0.25)) { showingSplash = false }
        }
        .task {
            registerForDiagnostics(model)
            // An install killed part-way through leaves a full app copy in temp.
            Installer.clearStaleStaging()
            await model.load()
        }
        .onReceive(NotificationCenter.default.publisher(for: .qstoreOpenURL)) { note in
            if let url = note.object as? URL { model.handle(url: url) }
        }
    }
}

extension Notification.Name {
    static let qstoreOpenURL = Notification.Name("qstoreOpenURL")
}

// MARK: - StoreApp entry

final class AppDelegate: NSObject, NSApplicationDelegate {
    func application(_ application: NSApplication, open urls: [URL]) {
        // The updater hands off here by opening a qstore:// link, so this has to
        // come forward from behind whatever the person was actually doing.
        if #available(macOS 14.0, *) { NSApp.activate() }
        else { NSApp.activate(ignoringOtherApps: true) }
        for url in urls {
            NotificationCenter.default.post(name: .qstoreOpenURL, object: url)
        }
    }
    func applicationShouldTerminateAfterLastWindowClosed(_ s: NSApplication) -> Bool { true }

    /// The standard panel, minus the bracketed build number.
    @objc func showAbout() {
        NSApp.orderFrontStandardAboutPanel(options: [.applicationVersion: ""])
    }

    /// Re-state the window chrome whenever the app comes forward.
    ///
    /// Doing it from the view's coordinator was not enough: if the view had no
    /// window yet when it tried to register, it never observed anything, and the
    /// grey title bar came back the first time the app was switched away from.
    /// The delegate always exists and always gets this.
    func applicationDidBecomeActive(_ notification: Notification) {
        applyChrome()
        // Again on the next turn of the run loop, in case AppKit restores its own
        // appearance after handing us this notification.
        DispatchQueue.main.async { [self] in applyChrome() }
    }

    private func applyChrome() {
        for window in NSApp.windows { WindowChrome.apply(to: window) }
    }

    /// The store is dark whatever the Mac is set to.
    ///
    /// The window paints its own near-black gradient, but every unstyled label
    /// took its colour from the system - so on a Mac in Light appearance the
    /// text came out black on that near-black ground and the app page was
    /// unreadable. It looked fine to everyone in Dark mode, which is why it
    /// took a colleague to find it.
    ///
    /// Set on NSApp rather than as .preferredColorScheme on the root view, so
    /// it reaches the alerts, popovers and open panels as well. This is the
    /// same call the website makes with <meta name="color-scheme" content="dark">.
    func applicationWillFinishLaunching(_ notification: Notification) {
        NSApp.appearance = NSAppearance(named: .darkAqua)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        // Before any view renders: working this out lazily from a view body
        // re-enters SwiftUI's layout and corrupts it.
        GitIdentity.prime()

        // Take over About. macOS appends CFBundleVersion in brackets after the
        // version and does it even when the two are identical - "Version 2.0
        // (2.0)". Retargeting the menu item is AppKit rather than SwiftUI's
        // .commands, which never surfaced an item under any placement.
        DispatchQueue.main.async { [self] in
            if let about = NSApp.mainMenu?.items.first?.submenu?.items.first {
                about.target = self
                about.action = #selector(showAbout)
            }
        }

        // Update notifications are on by default. This is an internal store on
        // company Macs, where everyone wants to know their tools moved on, and
        // a switch nobody finds is the same as a feature nobody has.
        UpdateNotifications.enableOnceByDefault()
    }
}

@main
struct QStoreApp: App {
    @NSApplicationDelegateAdaptor(AppDelegate.self) var delegate

    var body: some Scene {
        WindowGroup("QStore") {
            RootView()
        }
        .windowResizability(.contentMinSize)
        // The SwiftUI way to say what the AppKit calls were trying to say.
        // Setting titlebarAppearsTransparent by hand did not hold: SwiftUI put it
        // back to false whenever the app was activated, so the grey band returned
        // the first time anyone switched away and came back. Declaring the style
        // means SwiftUI is not fighting its own window.
        .windowStyle(.hiddenTitleBar)
    }
}

/// The launch screen: the store's mark on the window's own background.
///
/// Just the logo, no text and no spinner - it is on screen for a second, which is
/// not long enough to read anything. The icon comes from NSApp rather than being
/// loaded from disk, so nothing touches the filesystem while a view is being laid
/// out; doing that inside body evaluation is what corrupted SwiftUI's layout once
/// already.
struct SplashView: View {
    private static let icon = NSApp.applicationIconImage ?? NSImage()

    var body: some View {
        ZStack {
            Rectangle()
                .fill(Color(nsColor: .windowBackgroundColor))
            Image(nsImage: Self.icon)
                .resizable()
                .frame(width: 104, height: 104)
        }
        .ignoresSafeArea()
    }
}
