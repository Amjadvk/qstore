import SwiftUI
import AppKit

/// Publishing from the app: drop a .app, fill in what the CLI would have asked
/// at a prompt, and it runs `qstore ship` for you.
///
/// This needs a QStore checkout on the machine, because publishing signs and
/// pushes. Only people who have one see it, which is also the right gate: it is
/// the same permission boundary as push access to the repo.
enum PublishMode: String, CaseIterable, Identifiable {
    // QStore builds it from source and publishes the result. Named for the
    // outcome, and deliberately without the word "build" - sitting next to
    // "Publish a build" the two were hard to tell apart at a glance.
    case update = "Push Update"
    // Not "New App", however much it looks like one. It publishes a new app and
    // a new version of an existing one identically, and the old "Add a new app"
    // hid the only update route available to anyone whose source folder is not
    // on this Mac - which is everyone but the app's author.
    case newApp = "Publish New App"
    // Removing lives here rather than on the app's own page: a destructive
    // action does not belong next to Install, where the people it is not for
    // outnumber the one person it is.
    case remove = "Remove App"
    var id: String { rawValue }
}

@MainActor
final class PublishModel: ObservableObject {
    @Published var mode: PublishMode = .update
    /// Ids this Mac can build from source, from `qstore releasable`.
    @Published var localReleasable: [String] = []
    @Published var askedLocalReleasable = false
    @Published var discovering = false
    /// Which app is being removed, so its row can show progress and the rest of
    /// the list cannot be pressed meanwhile.
    @Published var removingAppId: String?
    @Published var releaseAppId = ""
    @Published var releaseVersion = ""
    @Published var bundlePath: String = ""
    @Published var appName = ""
    @Published var version = ""
    @Published var bundleId = ""
    @Published var isNewApp = true
    /// Set when the dropped app matched an existing one by name but not by
    /// identifier. Holds the identifier the store has on record.
    @Published var renamedFrom: String?
    @Published var descriptionText = ""
    @Published var category = ""
    @Published var notes = ""
    @Published var log = ""
    /// How far a running publish has got, for the animation that stands in for
    /// the log. Derived from the CLI's own output rather than guessed at from a
    /// timer, so it never claims a stage the tools have not reached.
    @Published private(set) var stage: PublishStage = .preparing
    @Published var running = false
    @Published var finished = false
    @Published var succeeded = false
    @Published var promptCopied = false

    /// Append CLI output and re-read which stage it puts us at.
    ///
    /// Every write to `log` goes through here. Doing it at the two call sites
    /// instead is how the first version ended up advancing the animation on a
    /// release but not on a publish.
    func note(_ text: String) {
        log += text
        let reached = PublishStage.reached(in: log)
        if reached.rawValue > stage.rawValue { stage = reached }
    }

    /// Put a paste-into-Claude prompt on the clipboard, describing what this
    /// store needs and what is wrong with this app. The person publishing is
    /// very likely the person who built the app with Claude, so the fix belongs
    /// there rather than in a log they cannot act on.
    func copyFixPrompt() {
        guard let repo = Self.repoPath else { return }
        var args = ["prompt"]
        if !bundlePath.isEmpty { args.append(bundlePath) }
        if !releaseAppId.isEmpty { args += ["--app", releaseAppId] }

        Task { [self] in
            let text = await Self.capture(repo: repo, args: args)
            await MainActor.run {
                guard !text.isEmpty else { return }
                NSPasteboard.general.clearContents()
                NSPasteboard.general.setString(text, forType: .string)
                promptCopied = true
            }
        }
    }

    /// Bring the checkout up to date before using it.
    ///
    /// The app updates itself through the store; bin/qstore only moves on a git
    /// pull. So the tools the app drives can be months older than the app driving
    /// them, and the failure looks like a bug in the app: 'claude-track' has no
    /// source recorded, from a CLI too old to know where sources are recorded.
    /// Publishing already pushes to this repo, so pulling first is in keeping.
    static func syncCheckout(repo: String) async -> (ok: Bool, output: String) {
        let p = Process()
        p.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        p.arguments = ["-C", repo, "pull", "--rebase", "--autostash",
                       "origin", "main"]
        let pipe = Pipe()
        p.standardOutput = pipe
        p.standardError = pipe
        do { try p.run() } catch { return (false, "could not run git: \(error)") }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        p.waitUntilExit()
        let text = String(data: data, encoding: .utf8) ?? ""
        return (p.terminationStatus == 0, text)
    }

    static func capture(repo: String, args: [String]) async -> String {
        let quoted = args.map { "'" + $0.replacingOccurrences(of: "'", with: "'\\''") + "'" }
            .joined(separator: " ")
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/bash")
        process.arguments = ["-lc", "cd '\(repo)' && ./bin/qstore \(quoted) 2>/dev/null"]
        let pipe = Pipe()
        process.standardOutput = pipe
        do { try process.run() } catch { return "" }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return String(data: data, encoding: .utf8) ?? ""
    }

    /// Which apps this Mac can build, read from the registry directly.
    ///
    /// This deliberately does not shell out to bin/qstore. The app updates itself
    /// through the store while the checkout only moves on a git pull, so anything
    /// the app needs from a *new* CLI subcommand is missing on every Mac but the
    /// one it was written on - which emptied this list for everyone.
    func loadLocalReleasable() {
        guard !askedLocalReleasable, let repo = Self.repoPath else { return }
        askedLocalReleasable = true

        let fm = FileManager.default
        let registry = (repo as NSString).appendingPathComponent("registry")
        let files = (try? fm.contentsOfDirectory(atPath: registry)) ?? []
        let mine = LocalSources.load(repo: repo)

        var ids: [String] = []

        // Folders recorded on this Mac come first: they are the ones the person
        // using this app actually has.
        for (id, entry) in mine {
            guard let folder = entry["path"] else { continue }
            var isDir: ObjCBool = false
            if fm.fileExists(atPath: folder, isDirectory: &isDir), isDir.boolValue {
                ids.append(id)
            }
        }

        for file in files where file.hasSuffix(".json") {
            let path = (registry as NSString).appendingPathComponent(file)
            guard let data = fm.contents(atPath: path),
                  let entry = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let id = entry["id"] as? String,
                  let source = entry["source"] as? [String: Any],
                  let build = source["build"] as? String, !build.isEmpty,
                  let sourcePath = source["path"] as? String, !sourcePath.isEmpty
            else { continue }

            // A relative path is relative to the checkout; that is how the client
            // itself is recorded, so it resolves on every colleague's Mac.
            var project = (sourcePath as NSString).expandingTildeInPath
            if !(project as NSString).isAbsolutePath {
                project = (repo as NSString).appendingPathComponent(project)
            }
            var isDir: ObjCBool = false
            if fm.fileExists(atPath: project, isDirectory: &isDir), isDir.boolValue,
               !ids.contains(id) {
                ids.append(id)
            }
        }

        localReleasable = ids
        // Landing on "Push Update" with nothing to pick is a dead end for
        // exactly the person who did not set the store up.
        if ids.isEmpty { mode = .newApp }
    }

    /// Take one of your own apps out of the store.
    ///
    /// The guard that matters is in the CLI, which refuses unless the git
    /// identity matches the one the store credited the app to. This only decides
    /// what to show, so the check is not trusted twice over.
    func remove(_ app: StoreApp, then done: @escaping () -> Void) {
        guard let repo = Self.repoPath, removingAppId == nil else { return }
        removingAppId = app.id
        Task { [self] in
            // Same reason publishing syncs first: the tools only move on a pull,
            // and `unpublish` is new enough that an older checkout lacks it.
            _ = await Self.syncCheckout(repo: repo)
            _ = await Self.capture(repo: repo, args: ["unpublish", app.id, "--yes"])
            await MainActor.run {
                removingAppId = nil
                done()
            }
        }
    }

    /// Ask the store tools to find project folders for apps that have none.
    ///
    /// Syncs the checkout first, because this leans on a command the tools only
    /// gained recently - the app updates itself while the checkout waits for a
    /// pull, and that gap has produced two confusing failures already.
    func discoverProjects() {
        guard let repo = Self.repoPath, !discovering else { return }
        discovering = true
        Task { [self] in
            _ = await Self.syncCheckout(repo: repo)
            _ = await Self.capture(repo: repo, args: ["discover"])
            await MainActor.run {
                discovering = false
                askedLocalReleasable = false
                loadLocalReleasable()
            }
        }
    }

    let categories = ["Productivity", "Developer Tools", "Utilities",
                      "Design", "Internal Tools", "Experiments"]

    /// Where the QStore checkout lives. Asked for once, then remembered.
    static var repoPath: String? {
        get { UserDefaults.standard.string(forKey: "QStoreRepoPath") }
        set { UserDefaults.standard.set(newValue, forKey: "QStoreRepoPath") }
    }

    static func looksLikeRepo(_ path: String) -> Bool {
        FileManager.default.isExecutableFile(
            atPath: (path as NSString).appendingPathComponent("bin/qstore"))
    }

    init() { category = categories.first ?? "" }

    func load(bundle url: URL, existing: [StoreApp]) {
        bundlePath = url.path
        let plist = url.appendingPathComponent("Contents/Info.plist").path
        let info = NSDictionary(contentsOfFile: plist)
        appName = (info?["CFBundleDisplayName"] as? String)
            ?? (info?["CFBundleName"] as? String)
            ?? url.deletingPathExtension().lastPathComponent
        version = (info?["CFBundleShortVersionString"] as? String) ?? "?"
        bundleId = (info?["CFBundleIdentifier"] as? String) ?? ""
        // Match on bundle id, the same way the CLI decides new vs existing.
        let incoming = bundleId
        renamedFrom = nil
        if !incoming.isEmpty,
           let match = existing.first(where: { $0.bundleId == incoming }) {
            adopt(match)
        } else if let sameName = existing.first(where: {
            $0.name.compare(appName, options: .caseInsensitive) == .orderedSame
        }) {
            // Same name, different identifier. Almost always one app whose id
            // changed between builds - publishing it as new would put a second
            // copy in the store under a near-identical name, which is far harder
            // to unpick than asking. Default to updating the app that is here.
            adopt(sameName)
            renamedFrom = sameName.bundleId ?? ""
        } else {
            isNewApp = true
        }
    }

    private func adopt(_ match: StoreApp) {
        isNewApp = false
        releaseAppId = match.id
        appName = match.name
        descriptionText = match.description
        category = match.category
    }

    var canPublish: Bool {
        guard !bundlePath.isEmpty, !running else { return false }
        if isNewApp {
            return !descriptionText.trimmingCharacters(in: .whitespaces).isEmpty
        }
        return true
    }

    var canRelease: Bool { !releaseAppId.isEmpty && !running }

    /// Build an existing app from source and publish it - the CLI's `release`.
    /// Nothing to build by hand and no path to drag in.
    func release() {
        guard let repo = Self.repoPath, !releaseAppId.isEmpty else { return }
        running = true
        finished = false
        log = ""
        stage = .preparing

        var args = ["release", releaseAppId]
        let wanted = releaseVersion.trimmingCharacters(in: .whitespaces)
        if !wanted.isEmpty { args.append(wanted) }
        if !notes.trimmingCharacters(in: .whitespaces).isEmpty {
            args += ["--notes", notes]
        }

        Task { [self] in
            // Update the tools before driving them, and show it, so an old
            // checkout is visible as an old checkout rather than as a puzzling
            // error from the command it runs next.
            let sync = await Self.syncCheckout(repo: repo)
            note("Updating store tools…\n" + sync.output)
            if !sync.ok {
                note("\nCould not update the store tools. Continuing with what "
                    + "is here, which may be out of date.\nIf this fails, run in "
                    + "Terminal:\n  cd \"\(repo)\" && git pull --rebase "
                    + "--autostash origin main\n\n")
            }
            let result = await Self.run(repo: repo, args: args) { line in
                Task { @MainActor in self.note(line) }
            }
            running = false
            finished = true
            succeeded = result
        }
    }

    func publish() {
        guard let repo = Self.repoPath else { return }
        running = true
        finished = false
        log = ""
        stage = .preparing

        var args = ["ship", bundlePath]
        if isNewApp {
            args += ["--description", descriptionText, "--category", category]
            args += ["--tagline", firstSentence(descriptionText)]
        } else if !releaseAppId.isEmpty {
            // Name the app explicitly. Without this, ship re-derives it from the
            // bundle identifier, and an app whose id changed lands in the store
            // twice under near-identical names.
            args += ["--app", releaseAppId]
        }
        if !notes.trimmingCharacters(in: .whitespaces).isEmpty {
            args += ["--notes", notes]
        }

        // Capture self strongly and hop back to the main actor once. Capturing
        // `weak self` here means capturing a var across a concurrency boundary,
        // which is an error under Swift 6.
        Task { [self] in
            // Update the tools before driving them, and show it, so an old
            // checkout is visible as an old checkout rather than as a puzzling
            // error from the command it runs next.
            let sync = await Self.syncCheckout(repo: repo)
            note("Updating store tools…\n" + sync.output)
            if !sync.ok {
                note("\nCould not update the store tools. Continuing with what "
                    + "is here, which may be out of date.\nIf this fails, run in "
                    + "Terminal:\n  cd \"\(repo)\" && git pull --rebase "
                    + "--autostash origin main\n\n")
            }
            let result = await Self.run(repo: repo, args: args) { line in
                Task { @MainActor in self.note(line) }
            }
            running = false
            finished = true
            succeeded = result

            // `ship` records where this was built, so one-step releases start
            // working by themselves. Deliberately not duplicated here: two
            // implementations of the same rule is how the app came to look for
            // build.sh while a project used build-app.sh.
            if result {
                askedLocalReleasable = false
                loadLocalReleasable()
            }
        }
    }

    /// The registry id a just-published bundle ended up under, read back from the
    /// registry by bundle identifier. A brand new app's id is chosen by the CLI,
    /// slugified from its name, so guessing it here would be wrong in exactly the
    /// cases that matter.
    private static func publishedId(repo: String, bundlePath: String) -> String? {
        let plist = (bundlePath as NSString).appendingPathComponent("Contents/Info.plist")
        guard let info = NSDictionary(contentsOfFile: plist),
              let wanted = info["CFBundleIdentifier"] as? String, !wanted.isEmpty
        else { return nil }

        let registry = (repo as NSString).appendingPathComponent("registry")
        let files = (try? FileManager.default.contentsOfDirectory(atPath: registry)) ?? []
        for file in files where file.hasSuffix(".json") {
            let path = (registry as NSString).appendingPathComponent(file)
            guard let data = FileManager.default.contents(atPath: path),
                  let entry = try? JSONSerialization.jsonObject(with: data)
                    as? [String: Any],
                  entry["bundleId"] as? String == wanted,
                  let id = entry["id"] as? String else { continue }
            return id
        }
        return nil
    }

    private func firstSentence(_ text: String) -> String {
        let flat = text.replacingOccurrences(of: "\n", with: " ")
        if let end = flat.range(of: #"[.!?](\s|$)"#, options: .regularExpression) {
            return String(flat[flat.startIndex..<end.upperBound])
                .trimmingCharacters(in: .whitespaces)
        }
        return flat.trimmingCharacters(in: .whitespaces)
    }

    /// Runs through a login shell so PATH includes node/npx, which the deploy
    /// step needs and a GUI process does not inherit.
    private static func run(repo: String, args: [String],
                            onOutput: @escaping (String) -> Void) async -> Bool {
        let quoted = args.map { "'" + $0.replacingOccurrences(of: "'", with: "'\\''") + "'" }
            .joined(separator: " ")
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/bash")
        process.arguments = ["-lc", "cd '\(repo)' && ./bin/qstore \(quoted) 2>&1"]
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = pipe

        pipe.fileHandleForReading.readabilityHandler = { handle in
            let data = handle.availableData
            if let text = String(data: data, encoding: .utf8), !text.isEmpty {
                // Strip ANSI colour so the log reads cleanly in a SwiftUI Text.
                let clean = text.replacingOccurrences(
                    of: "\u{1B}\\[[0-9;]*m", with: "", options: .regularExpression)
                onOutput(clean)
            }
        }
        do { try process.run() } catch {
            onOutput("Could not run qstore: \(error.localizedDescription)\n")
            return false
        }
        process.waitUntilExit()

        // Drain whatever is still buffered. Clearing the handler and stopping
        // here loses the tail - which is exactly where the error message is, so
        // a failed release showed a log that stopped mid-build.
        pipe.fileHandleForReading.readabilityHandler = nil
        let remainder = pipe.fileHandleForReading.readDataToEndOfFile()
        if let text = String(data: remainder, encoding: .utf8), !text.isEmpty {
            onOutput(text.replacingOccurrences(
                of: "\u{1B}\\[[0-9;]*m", with: "", options: .regularExpression))
        }
        if process.terminationStatus != 0 {
            onOutput("\nqstore exited with status \(process.terminationStatus).\n")
        }
        return process.terminationStatus == 0
    }
}

struct PublishView: View {
    @ObservedObject var store: StoreModel
    @StateObject private var model = PublishModel()
    /// Leaving this screen. Owned by the caller, because as a plain view
    /// `dismiss()` closes the window rather than going back.
    var onClose: () -> Void = {}
    @State private var repoPath = PublishModel.repoPath ?? ""
    @State private var dropTargeted = false
    @State private var diagnosticsCopied = false
    @State private var editingCredit = false
    @State private var creditName = ""
    @State private var creditEmail = ""

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if !PublishModel.looksLikeRepo(repoPath) {
                SetupView(store: store) {
                    repoPath = PublishModel.repoPath ?? ""
                }
            } else if model.running {
                // The forms go away entirely while this runs. There is nothing
                // useful to do to them mid-publish, and leaving them up made the
                // wait feel like the app had ignored the button.
                PublishingView(model: model, subject: subject)
            } else if model.finished {
                result
            } else {
                Picker("", selection: $model.mode) {
                    ForEach(PublishMode.allCases) { Text($0.rawValue).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .padding(.horizontal, 20)
                .padding(.top, 14)

                creditLine

                switch model.mode {
                case .update: updateForm
                case .newApp: form
                case .remove: removeForm
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .onAppear { model.loadLocalReleasable() }
    }

    // Setup lives in SetupView, which verifies each prerequisite instead of
    // asking for a path someone may not have yet.

    // MARK: - releasing an existing app

    /// What is being published, named. Comes from the dropped bundle for a new
    /// app and from the picked row for an update, which are the only two things
    /// that can be running.
    private var subject: String {
        if model.mode == .update,
           let app = releasable.first(where: { $0.id == model.releaseAppId }) {
            let wanted = model.releaseVersion.trimmingCharacters(in: .whitespaces)
            return "\(app.name) \(wanted.isEmpty ? nextVersion(app.latest.version) : wanted)"
        }
        if !model.appName.isEmpty {
            return "\(model.appName) \(model.version)"
        }
        return ""
    }

    /// Asked of this Mac, not of the catalog. A source block is shared with every
    /// colleague but the path inside it exists on one machine, so the catalog's
    /// list offered everyone apps whose folder belongs to someone else and whose
    /// build could only fail.
    private var releasable: [StoreApp] {
        let ids = model.localReleasable
        return (store.catalog?.apps ?? []).filter { ids.contains($0.id) }
    }

    /// Your apps that this Mac cannot build yet.
    private var missingOwnApps: Int {
        (store.catalog?.apps ?? []).filter {
            publishedByMe($0) && !model.localReleasable.contains($0.id)
        }.count
    }

    /// One button for all of them, rather than a folder picker per app - which is
    /// the shape this took first, and does not survive a store with twenty apps.
    /// It matches projects to apps by bundle identifier, so nobody is asked to
    /// point at anything.
    @ViewBuilder private var findProjectsButton: some View {
        Button(model.discovering ? "Looking…" : "Find my projects") {
            model.discoverProjects()
        }
        .font(.system(size: 11.5))
        .disabled(model.discovering)
    }

    /// Who this release will be credited to, and a way to correct it.
    ///
    /// Setup asks for this, but setup only appears before the store folder
    /// exists - so anyone whose git name was already set got credited silently
    /// and had nowhere to change it afterwards. Shown on every publish because
    /// this is the moment it gets written into the store.
    private var creditLine: some View {
        HStack(spacing: 6) {
            Text("Publishing as")
                .font(.system(size: 11.5)).foregroundStyle(.tertiary)
            Text(GitIdentity.current.name.isEmpty ? "nobody — set a name"
                                                : GitIdentity.current.name)
                .font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(GitIdentity.current.name.isEmpty ? .orange : .secondary)
            Button("Change…") { editingCredit = true }
                .buttonStyle(.borderless)
                .font(.system(size: 11.5))
            Spacer()
        }
        .padding(.horizontal, 20)
        .padding(.top, 10)
        .popover(isPresented: $editingCredit, arrowEdge: .bottom) {
            VStack(alignment: .leading, spacing: 8) {
                Text("How should your apps be credited?")
                    .font(.system(size: 12.5, weight: .medium))
                Text("This name appears on every app you publish.")
                    .font(.system(size: 11)).foregroundStyle(.tertiary)
                TextField("Your name", text: $creditName).glassField()
                TextField("you@qburst.com", text: $creditEmail)
                    .glassField()
                HStack {
                    Button("Save") {
                        GitIdentity.save(name: creditName, email: creditEmail)
                        editingCredit = false
                    }
                    .keyboardShortcut(.defaultAction)
                    .disabled(creditName.trimmingCharacters(in: .whitespaces).isEmpty)
                    Button("Cancel") { editingCredit = false }
                }
            }
            .padding(14)
            .frame(width: 260)
        }
        // Single-argument onChange: the two-argument form is macOS 14, and this
        // app targets 13.
        .onChange(of: editingCredit) { opening in
            guard opening else { return }
            creditName = GitIdentity.current.name
            creditEmail = GitIdentity.current.email
        }
    }

    private var updateForm: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if releasable.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("No app on this Mac can be built from here")
                            .font(.system(size: 13, weight: .semibold))
                        Text("Build your app, then use Publish New App — that covers "
                             + "a new app and a new version of one already here. "
                             + "QStore remembers where you built it, so next time "
                             + "it can do the building for you.")
                            .font(.system(size: 12.5)).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                        HStack(spacing: 8) {
                            Button("Publish New App") { model.mode = .newApp }
                            findProjectsButton
                        }
                        .padding(.top, 2)
                    }
                } else {
                    Text("Pick an app. It gets built from source and published — "
                         + "no need to build it yourself first.")
                        .font(.system(size: 12.5)).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)

                    VStack(spacing: 0) {
                        ForEach(Array(releasable.enumerated()), id: \.element.id) { i, app in
                            appChoice(app)
                            if i < releasable.count - 1 { Divider() }
                        }
                    }
                    .glassPanel(cornerRadius: 11)

                    if missingOwnApps > 0 {
                        HStack(spacing: 8) {
                            Text("\(missingOwnApps) of your apps "
                                 + "\(missingOwnApps == 1 ? "is" : "are") missing here.")
                                .font(.system(size: 11.5)).foregroundStyle(.tertiary)
                            findProjectsButton
                        }
                    }


                    if let picked = releasable.first(where: { $0.id == model.releaseAppId }) {
                        field("Version",
                              hint: "Leave blank to use the next one up.") {
                            TextField(nextVersion(picked.latest.version),
                                      text: $model.releaseVersion)
                                .glassField()
                                .frame(width: 140)
                        }
                        field("What changed?",
                              hint: "Shown in the update prompt. Left blank, it is "
                                  + "read from a CHANGELOG.md if you keep one.") {
                            MarkdownEditor(text: $model.notes, height: 80)
                                .glassBox()
                        }
                    }

                    HStack {
                        Spacer()
                        Button(model.running ? "Releasing…" : "Build and Publish") {
                            model.release()
                        }
                        .buttonStyle(PrimaryAction())
                        .disabled(!model.canRelease)
                    }

                    if model.running || !model.log.isEmpty { logView }
                }
            }
            .padding(20)
        }
    }

    // MARK: - removing your own apps

    /// Everything you published, buildable from here or not. Deliberately not
    /// filtered to the buildable ones: a wrong upload is exactly the case where
    /// no source folder was ever recorded.
    private var myApps: [StoreApp] {
        (store.catalog?.apps ?? []).filter { publishedByMe($0) }
    }

    private var removeForm: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if myApps.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("You have not published anything yet")
                            .font(.system(size: 13, weight: .semibold))
                        Text("Only the person the store credits with publishing an "
                             + "app can remove it. Yours will appear here.")
                            .font(.system(size: 12.5)).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                } else {
                    Text("Removing an app takes it out of the store and stops its "
                         + "updates. Anyone who already installed it keeps their "
                         + "copy, and the release stays in the repository's "
                         + "history, so it can be put back.")
                        .font(.system(size: 12.5)).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)

                    VStack(spacing: 0) {
                        ForEach(Array(myApps.enumerated()), id: \.element.id) { i, app in
                            removeRow(app)
                            if i < myApps.count - 1 { Divider() }
                        }
                    }
                    .glassPanel(cornerRadius: 11)
                }
            }
            .padding(20)
        }
    }

    private func removeRow(_ app: StoreApp) -> some View {
        HStack(spacing: 11) {
            AppIcon(app: app, size: 34)
            VStack(alignment: .leading, spacing: 1) {
                Text(app.name).font(.system(size: 13, weight: .medium))
                Text("\(app.latest.version)  ·  \(app.releases.count) release"
                     + (app.releases.count == 1 ? "" : "s"))
                    .font(.system(size: 11)).foregroundStyle(.secondary)
            }
            Spacer()
            Button("Remove…") { confirmRemove(app) }
                .buttonStyle(DangerAction())
                .disabled(model.removingAppId != nil)
            if model.removingAppId == app.id {
                ProgressView().controlSize(.small)
            }
        }
        .padding(.horizontal, 12).padding(.vertical, 9)
    }

    private func confirmRemove(_ app: StoreApp) {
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
        model.remove(app) { Task { await store.load() } }
    }

    private func appChoice(_ app: StoreApp) -> some View {
        let picked = model.releaseAppId == app.id
        return Button {
            model.releaseAppId = app.id
            model.releaseVersion = ""
        } label: {
            HStack(spacing: 11) {
                AppIcon(app: app, size: 34)
                VStack(alignment: .leading, spacing: 1) {
                    Text(app.name).font(.system(size: 13, weight: .medium))
                    Text("\(app.latest.version)  →  \(nextVersion(app.latest.version))")
                        .font(.system(size: 11)).foregroundStyle(.secondary)
                }
                Spacer()
                Image(systemName: picked ? "largecircle.fill.circle" : "circle")
                    .foregroundStyle(picked ? Color.accentColor : Color.secondary.opacity(0.5))
            }
            .padding(.horizontal, 12).padding(.vertical, 9)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: - adding a new app

    private var form: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                // Said before the drop, because which one it is decides whether
                // anyone has to fill anything in.
                Text("Works for a new app and for a new version of one already "
                     + "here — it tells which from the app's bundle identifier.")
                    .font(.system(size: 12.5)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                dropZone

                if !model.bundlePath.isEmpty {
                    HStack(spacing: 8) {
                        Text(model.isNewApp ? "New app" : "Update")
                            .font(.system(size: 10.5, weight: .semibold))
                            .padding(.horizontal, 7).padding(.vertical, 2)
                            .background(model.isNewApp ? Color.accentColor.opacity(0.22)
                                                       : Color.secondary.opacity(0.18),
                                        in: Capsule())
                        Text("\(model.appName) \(model.version)")
                            .font(.system(size: 13, weight: .medium))
                    }

                    if let was = model.renamedFrom {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("This app's identifier changed")
                                .font(.system(size: 12.5, weight: .semibold))
                            Text("The store has \(model.appName) as "
                                 + "\(was.isEmpty ? "no identifier" : was), and this "
                                 + "build is \(model.bundleId). Publishing as an "
                                 + "update keeps one app and fixes the mismatch. "
                                 + "Publishing as new would put a second "
                                 + "\(model.appName) in the store.")
                                .font(.system(size: 12)).foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                            Button("Publish as a new app instead") {
                                model.isNewApp = true
                                model.renamedFrom = nil
                                model.releaseAppId = ""
                            }
                            .font(.system(size: 11.5))
                        }
                        .padding(10)
                        .background(Color.orange.opacity(0.12),
                                    in: RoundedRectangle(cornerRadius: 8))
                    }

                    if model.isNewApp {
                        field("What does it do?",
                              hint: "The first sentence becomes the one-liner on its card.") {
                            MarkdownEditor(text: $model.descriptionText, height: 96)
                                .glassBox()
                        }
                        field("Category", hint: nil) {
                            Picker("", selection: $model.category) {
                                ForEach(model.categories, id: \.self) { Text($0) }
                            }
                            .labelsHidden()
                            .frame(width: 200)
                        }
                    }

                    field("What changed?",
                          hint: model.isNewApp
                            ? "Optional for a first release."
                            : "Shown in the update prompt. Worth a line.") {
                        MarkdownEditor(text: $model.notes, height: 72)
                            .glassBox()
                    }

                    HStack {
                        Spacer()
                        Button(model.running ? "Publishing…" : "Publish") {
                            model.publish()
                        }
                        .buttonStyle(PrimaryAction())
                        .disabled(!model.canPublish)
                    }

                    if model.running || !model.log.isEmpty {
                        logView
                    }
                }
            }
            .padding(20)
        }
    }

    private var dropZone: some View {
        RoundedRectangle(cornerRadius: 11)
            .strokeBorder(style: StrokeStyle(lineWidth: 1.5, dash: [6, 4]))
            .foregroundStyle(dropTargeted ? Color.accentColor : Color.secondary.opacity(0.45))
            .frame(height: 88)
            .overlay(
                VStack(spacing: 5) {
                    Image(systemName: "arrow.down.app")
                        .font(.system(size: 20))
                        .foregroundStyle(.secondary)
                    Text(model.bundlePath.isEmpty
                         ? "Drag your built .app here"
                         : (model.bundlePath as NSString).lastPathComponent)
                        .font(.system(size: 12.5))
                    Button("or choose a file…") { chooseBundle() }
                        .buttonStyle(.borderless).font(.system(size: 11.5))
                }
            )
            .onDrop(of: ["public.file-url"], isTargeted: $dropTargeted) { providers in
                guard let provider = providers.first else { return false }
                _ = provider.loadObject(ofClass: URL.self) { url, _ in
                    guard let url, url.pathExtension == "app" else { return }
                    Task { @MainActor in
                        model.load(bundle: url, existing: store.catalog?.apps ?? [])
                    }
                }
                return true
            }
    }

    private func chooseBundle() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = true
        panel.allowedContentTypes = [.application]
        panel.prompt = "Use This App"
        if panel.runModal() == .OK, let url = panel.url {
            model.load(bundle: url, existing: store.catalog?.apps ?? [])
        }
    }

    private var logView: some View { PublishLog(text: model.log) }

    // MARK: - result

    private var result: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                // The same mark the wait was drawn on, with its last block lit.
                // It is the payoff for having watched the other three fill.
                if model.succeeded {
                    PublishMark(completed: 4, changedAt: Date(), size: 40,
                                animated: false)
                        .frame(width: 40, height: 40)
                } else {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .foregroundStyle(.orange)
                }
                Text(model.succeeded
                     ? (model.mode == .update
                        ? "Released. The store is up to date."
                        : "\(model.appName) \(model.version) is live")
                     : (model.mode == .update
                        ? "The release did not finish"
                        : "Publishing did not finish"))
                    .font(.system(size: 14, weight: .semibold))
            }
            if model.succeeded {
                logView
            } else {
                // A failed publish is almost always the app not being ready.
                // Offer the fix rather than a log full of terms.
                VStack(alignment: .leading, spacing: 8) {
                    Text("Built this app with Claude?")
                        .font(.system(size: 13, weight: .semibold))
                    Text("Then let it fix this. Copy the instructions below and "
                         + "paste them into Claude in your app's project — they "
                         + "say what this store needs and what is wrong with your "
                         + "app right now. Then come back and publish again.")
                        .font(.system(size: 12)).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack(spacing: 8) {
                        Button(model.promptCopied
                               ? "Copied — paste it into Claude"
                               : "Copy instructions for Claude") {
                            model.copyFixPrompt()
                        }
                        .buttonStyle(PrimaryAction())
                        if model.promptCopied {
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundStyle(.green)
                        }
                    }
                }
                .padding(12)
                .background(Color.accentColor.opacity(0.10),
                            in: RoundedRectangle(cornerRadius: 9))

                DisclosureGroup("Technical details") { logView }
                    .font(.system(size: 12))
            }

            HStack {
                Button("Do another") {
                    model.finished = false
                    model.log = ""
                    model.bundlePath = ""
                    model.notes = ""
                    model.releaseVersion = ""
                    model.promptCopied = false
                }
                Spacer()
                Button("Done") {
                    Task { await store.load() }
                    onClose()
                }
                .buttonStyle(PrimaryAction())
            }
        }
        .padding(20)
    }

    @ViewBuilder
    private func field<Content: View>(_ label: String, hint: String?,
                                      @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(label).font(.system(size: 12.5, weight: .medium))
            content()
            if let hint {
                Text(hint).font(.system(size: 11)).foregroundStyle(.tertiary)
            }
        }
    }
}
