import SwiftUI
import AppKit

/// Publishing from the app: drop a .app, fill in what the CLI would have asked
/// at a prompt, and it runs `qstore ship` for you.
///
/// This needs a QStore checkout on the machine, because publishing signs and
/// pushes. Only people who have one see it, which is also the right gate: it is
/// the same permission boundary as push access to the repo.
@MainActor
final class PublishModel: ObservableObject {
    @Published var bundlePath: String = ""
    @Published var appName = ""
    @Published var version = ""
    @Published var bundleId = ""
    @Published var isNewApp = true
    @Published var descriptionText = ""
    @Published var category = ""
    @Published var notes = ""
    @Published var log = ""
    @Published var running = false
    @Published var finished = false
    @Published var succeeded = false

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
        if !incoming.isEmpty,
           let match = existing.first(where: { $0.bundleId == incoming }) {
            isNewApp = false
            appName = match.name
            descriptionText = match.description
            category = match.category
        } else {
            isNewApp = true
        }
    }

    var canPublish: Bool {
        guard !bundlePath.isEmpty, !running else { return false }
        if isNewApp {
            return !descriptionText.trimmingCharacters(in: .whitespaces).isEmpty
        }
        return true
    }

    func publish() {
        guard let repo = Self.repoPath else { return }
        running = true
        finished = false
        log = ""

        var args = ["ship", bundlePath]
        if isNewApp {
            args += ["--description", descriptionText, "--category", category]
            args += ["--tagline", firstSentence(descriptionText)]
        }
        if !notes.trimmingCharacters(in: .whitespaces).isEmpty {
            args += ["--notes", notes]
        }

        // Capture self strongly and hop back to the main actor once. Capturing
        // `weak self` here means capturing a var across a concurrency boundary,
        // which is an error under Swift 6.
        Task { [self] in
            let result = await Self.run(repo: repo, args: args) { line in
                Task { @MainActor in self.log += line }
            }
            running = false
            finished = true
            succeeded = result
        }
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
        pipe.fileHandleForReading.readabilityHandler = nil
        return process.terminationStatus == 0
    }
}

struct PublishView: View {
    @ObservedObject var store: StoreModel
    @StateObject private var model = PublishModel()
    @Environment(\.dismiss) private var dismiss
    @State private var repoPath = PublishModel.repoPath ?? ""
    @State private var dropTargeted = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("Publish an app").font(.system(size: 16, weight: .semibold))
                Spacer()
                Button("Close") { dismiss() }.buttonStyle(.borderless)
            }
            .padding(16)
            Divider()

            if !PublishModel.looksLikeRepo(repoPath) {
                repoSetup
            } else if model.finished {
                result
            } else {
                form
            }
        }
        .frame(width: 540, height: 560)
    }

    // MARK: - one-time repo setup

    private var repoSetup: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Where is the QStore folder?")
                .font(.system(size: 14, weight: .semibold))
            Text("Publishing builds, signs and pushes, so it runs the qstore "
                 + "command from your checkout. Pick that folder once and this "
                 + "app will remember it.")
                .font(.system(size: 12.5)).foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            HStack {
                TextField("/path/to/QStore", text: $repoPath)
                    .textFieldStyle(.roundedBorder)
                Button("Choose…") { chooseRepo() }
            }
            if !repoPath.isEmpty && !PublishModel.looksLikeRepo(repoPath) {
                Text("That folder has no bin/qstore in it.")
                    .font(.system(size: 12)).foregroundStyle(.red)
            }
            Spacer()
            Text("Do not have a checkout? You only need one to publish. "
                 + "Installing apps works without it.")
                .font(.system(size: 11.5)).foregroundStyle(.tertiary)
        }
        .padding(20)
    }

    private func chooseRepo() {
        let panel = NSOpenPanel()
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.prompt = "Use This Folder"
        if panel.runModal() == .OK, let url = panel.url {
            repoPath = url.path
            if PublishModel.looksLikeRepo(url.path) {
                PublishModel.repoPath = url.path
            }
        }
    }

    // MARK: - the form

    private var form: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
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

                    if model.isNewApp {
                        field("What does it do?",
                              hint: "The first sentence becomes the one-liner on its card.") {
                            TextEditor(text: $model.descriptionText)
                                .font(.system(size: 12.5))
                                .frame(height: 96)
                                .overlay(RoundedRectangle(cornerRadius: 5)
                                    .stroke(Color.secondary.opacity(0.3)))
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
                        TextEditor(text: $model.notes)
                            .font(.system(size: 12.5))
                            .frame(height: 72)
                            .overlay(RoundedRectangle(cornerRadius: 5)
                                .stroke(Color.secondary.opacity(0.3)))
                    }

                    HStack {
                        Spacer()
                        Button(model.running ? "Publishing…" : "Publish") {
                            model.publish()
                        }
                        .buttonStyle(.borderedProminent)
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

    private var logView: some View {
        ScrollView {
            Text(model.log.isEmpty ? "Starting…" : model.log)
                .font(.system(size: 11, design: .monospaced))
                .textSelection(.enabled)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(8)
        }
        .frame(height: 150)
        .background(Color.primary.opacity(0.05),
                    in: RoundedRectangle(cornerRadius: 7))
    }

    // MARK: - result

    private var result: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                Image(systemName: model.succeeded
                      ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                    .foregroundStyle(model.succeeded ? .green : .orange)
                Text(model.succeeded
                     ? "\(model.appName) \(model.version) is live"
                     : "Publishing did not finish")
                    .font(.system(size: 14, weight: .semibold))
            }
            logView
            HStack {
                Button("Publish another") {
                    model.finished = false
                    model.log = ""
                    model.bundlePath = ""
                    model.notes = ""
                }
                Spacer()
                Button("Done") {
                    Task { await store.load() }
                    dismiss()
                }
                .buttonStyle(.borderedProminent)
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
