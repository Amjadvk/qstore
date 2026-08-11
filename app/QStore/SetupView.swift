import SwiftUI
import AppKit

/// One-time setup for publishing.
///
/// The four terminal steps a new publisher used to follow by hand. Each is
/// checked rather than assumed, so the panel says what is actually missing
/// instead of a wall of instructions that may not apply.
///
/// The steps that need a human - Homebrew's password prompt, `gh auth login`
/// opening a browser - are handed to Terminal, where they work properly. A GUI
/// process driving them silently is how you get a spinner that never ends.
struct SetupStep: Identifiable {
    let id: String
    let label: String
    var detail: String
    var done: Bool
}

@MainActor
final class SetupModel: ObservableObject {
    @Published var steps: [SetupStep] = []
    @Published var checking = false
    @Published var openedTerminal = false
    @Published var access: RepoAccess = .none
    /// What git currently reports, so the credit fields start filled in rather
    /// than blank. Someone who already has a git name never saw this panel ask,
    /// and got credited with whatever that name happened to be.
    @Published var gitName = ""
    @Published var gitEmail = ""
    @Published var savedIdentity = false

    /// How this Mac can reach the repo, if at all.
    enum RepoAccess: Equatable {
        case https      // git already has GitHub credentials
        case ssh        // an SSH key works
        case none

        var detail: String {
            switch self {
            case .https: return "already signed in to git — nothing to do"
            case .ssh:   return "via your SSH key — nothing to do"
            case .none:  return "cannot reach it yet"
            }
        }
    }

    static func repoAccess(slug: String) -> RepoAccess {
        guard !slug.isEmpty else { return .none }
        if run("/bin/bash", ["-lc",
               "GIT_TERMINAL_PROMPT=0 git ls-remote https://github.com/\(slug).git -h HEAD"]
        ).status == 0 { return .https }
        if run("/bin/bash", ["-lc",
               "GIT_SSH_COMMAND='ssh -o BatchMode=yes -o ConnectTimeout=5' "
               + "git ls-remote git@github.com:\(slug).git -h HEAD"]
        ).status == 0 { return .ssh }
        return .none
    }

    var repoSlug: String = ""
    /// Default clone location. Predictable so the app can find it again.
    var destination: String {
        (NSHomeDirectory() as NSString).appendingPathComponent("QStore")
    }

    var allDone: Bool { !steps.isEmpty && steps.allSatisfy(\.done) }
    var missing: [SetupStep] { steps.filter { !$0.done } }

    func refresh() async {
        checking = true
        defer { checking = false }

        let ghPath = Self.which("gh")
        let hasGH = ghPath != nil
        let hasCrypto = Self.run("/usr/bin/python3",
                                 ["-c", "import cryptography"]).status == 0
        // Test whether the repo is actually reachable rather than whether a
        // particular tool has been logged into. Anyone whose git already has
        // GitHub credentials - an osxkeychain entry, or an SSH key - needs no
        // sign-in at all, and being told to run `gh auth login` anyway is busywork.
        access = Self.repoAccess(slug: repoSlug)

        let existing = PublishModel.repoPath ?? destination
        let cloned = PublishModel.looksLikeRepo(existing)
        if cloned { PublishModel.repoPath = existing }

        let name = Self.gitConfig("user.name")
        let email = Self.gitConfig("user.email")
        gitName = name
        gitEmail = email

        var built: [SetupStep] = [
            SetupStep(id: "crypto", label: "Signing library",
                      detail: hasCrypto ? "installed" : "not installed",
                      done: hasCrypto),
            SetupStep(id: "access", label: "Access to the store repo",
                      detail: access.detail, done: access != .none),
        ]
        // gh is only worth installing when it is the way in. If git can already
        // reach the repo, it is not needed for anything.
        if access == .none && !hasGH {
            built.insert(
                SetupStep(id: "gh", label: "GitHub command line tool",
                          detail: "needed to sign in", done: false),
                at: 1)
        }
        built += [
            SetupStep(id: "clone", label: "Store folder on this Mac",
                      detail: cloned ? existing : "not downloaded yet",
                      done: cloned),
            SetupStep(id: "identity", label: "Your name and email",
                      detail: name.isEmpty ? "not set"
                                           : "\(name) <\(email.isEmpty ? "no email" : email)>",
                      done: !name.isEmpty && !email.isEmpty),
        ]
        steps = built
    }

    /// Write a script covering only what is missing, and open it in Terminal.
    func runSetupInTerminal(name: String, email: String) {
        var lines = [
            "#!/bin/bash",
            "# QStore publishing setup. Generated by QStore.app.",
            "set -u",
            "echo",
            "echo '── Setting up QStore publishing ──'",
            "echo",
        ]
        let ids = Set(missing.map(\.id))
        // Clone over whatever already works, so someone with SSH keys is not
        // pushed through an HTTPS sign-in they do not need.
        let cloneCommand: String = {
            switch access {
            case .ssh:
                return "git clone git@github.com:\(repoSlug).git '\(destination)'"
            case .https:
                return "git clone https://github.com/\(repoSlug).git '\(destination)'"
            case .none:
                return "gh repo clone \(repoSlug) '\(destination)'"
            }
        }()

        if ids.contains("gh") {
            lines += [
                "if ! command -v brew >/dev/null 2>&1; then",
                "  echo 'Homebrew is needed first. Install it from https://brew.sh then run this again.'",
                "  exit 1",
                "fi",
                "echo '▸ Installing the GitHub command line tool…'",
                "brew install gh || exit 1",
            ]
        }
        if ids.contains("crypto") {
            lines += [
                "echo '▸ Installing the signing library…'",
                "python3 -m pip install --user cryptography || exit 1",
            ]
        }
        if ids.contains("identity") {
            let safeName = name.replacingOccurrences(of: "'", with: "'\\''")
            let safeEmail = email.replacingOccurrences(of: "'", with: "'\\''")
            lines += [
                "echo '▸ Recording your name and email…'",
                "git config --global user.name '\(safeName)'",
                "git config --global user.email '\(safeEmail)'",
            ]
        }
        if ids.contains("access") {
            lines += [
                "echo",
                "echo '▸ Signing in to GitHub. Choose GitHub.com, then HTTPS,'",
                "echo '  and authenticate in the browser when it opens.'",
                "echo",
                "gh auth login || exit 1",
                "gh auth setup-git || true",
            ]
        }
        if ids.contains("clone") {
            lines += [
                "echo",
                "echo '▸ Downloading the store…'",
                "if [ -d '\(destination)/.git' ]; then",
                "  git -C '\(destination)' pull --ff-only || true",
                "else",
                "  \(cloneCommand) || {",
                "    echo",
                "    echo 'Could not download it. The store repo is private, so ask the'",
                "    echo 'maintainer to add you as a collaborator, accept the email invite,'",
                "    echo 'then run this again.'",
                "    exit 1",
                "  }",
                "fi",
            ]
        }
        lines += [
            "echo",
            "echo '✅ Done. Go back to QStore and press Re-check.'",
            "echo",
        ]

        let script = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("qstore-setup-\(UUID().uuidString).command")
        do {
            try lines.joined(separator: "\n").write(to: script, atomically: true,
                                                    encoding: .utf8)
            try FileManager.default.setAttributes(
                [.posixPermissions: 0o755], ofItemAtPath: script.path)
            NSWorkspace.shared.open(script)
            openedTerminal = true
        } catch {
            NSSound.beep()
        }
    }

    // MARK: - probes

    private static func which(_ tool: String) -> String? {
        // A login shell, so Homebrew's path is on PATH like it is in Terminal.
        let out = run("/bin/bash", ["-lc", "command -v \(tool)"])
        let path = out.text.trimmingCharacters(in: .whitespacesAndNewlines)
        return out.status == 0 && !path.isEmpty ? path : nil
    }

    private static func gitConfig(_ key: String) -> String {
        run("/bin/bash", ["-lc", "git config --global \(key)"])
            .text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Set how this person is credited. Writes git's global identity, because
    /// that is what the store reads when it records a publisher - keeping a
    /// separate QStore-only name would leave the two disagreeing.
    ///
    /// Done here rather than in the Terminal script: it needs no password and no
    /// browser, so sending someone to a terminal for it is busywork.
    func saveIdentity(name: String, email: String) async {
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let e = email.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !n.isEmpty else { return }
        Self.run("/usr/bin/git", ["config", "--global", "user.name", n])
        if !e.isEmpty {
            Self.run("/usr/bin/git", ["config", "--global", "user.email", e])
        }
        savedIdentity = true
        await refresh()
    }

    @discardableResult
    private static func run(_ launch: String, _ args: [String]) -> (status: Int32, text: String) {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: launch)
        process.arguments = args
        let pipe = Pipe()
        process.standardOutput = pipe
        process.standardError = Pipe()
        do { try process.run() } catch { return (1, "") }
        let data = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        return (process.terminationStatus, String(data: data, encoding: .utf8) ?? "")
    }
}

struct SetupView: View {
    @ObservedObject var store: StoreModel
    var onReady: () -> Void

    @StateObject private var model = SetupModel()
    @State private var name = ""
    @State private var email = ""

    /// True once the fields differ from what git reports, which is when there is
    /// something to save.
    private var identityChanged: Bool {
        let n = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let e = email.trimmingCharacters(in: .whitespacesAndNewlines)
        return n != model.gitName || e != model.gitEmail
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                Text("Set up publishing")
                    .font(.system(size: 15, weight: .semibold))
                Text("A few one-time things, then you can publish from here. "
                     + "This is only needed to publish — installing apps needs none of it.")
                    .font(.system(size: 12.5)).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)

                VStack(spacing: 0) {
                    ForEach(Array(model.steps.enumerated()), id: \.element.id) { i, step in
                        HStack(alignment: .top, spacing: 10) {
                            Image(systemName: step.done
                                  ? "checkmark.circle.fill" : "circle.dashed")
                                .foregroundStyle(step.done ? .green : .secondary)
                                .font(.system(size: 13))
                            VStack(alignment: .leading, spacing: 1) {
                                Text(step.label).font(.system(size: 12.5, weight: .medium))
                                Text(step.detail).font(.system(size: 11))
                                    .foregroundStyle(.tertiary)
                                    .textSelection(.enabled)
                            }
                            Spacer()
                        }
                        .padding(.vertical, 8)
                        if i < model.steps.count - 1 { Divider() }
                    }
                }
                .padding(.horizontal, 12)
                .background(Color.primary.opacity(0.045),
                            in: RoundedRectangle(cornerRadius: 9))

                // Always shown, pre-filled with git's identity. It used to appear
                // only when git had no name at all, so anyone who already had one
                // was credited with it silently and never got asked - which is
                // how a publisher ends up listed under a name they did not pick.
                VStack(alignment: .leading, spacing: 6) {
                    Text("How should your apps be credited?")
                        .font(.system(size: 12.5, weight: .medium))
                    Text("This name appears on every app you publish.")
                        .font(.system(size: 11.5)).foregroundStyle(.tertiary)
                    TextField("Your name", text: $name).textFieldStyle(.roundedBorder)
                    TextField("you@qburst.com", text: $email)
                        .textFieldStyle(.roundedBorder)
                    if identityChanged {
                        HStack(spacing: 8) {
                            Button("Save name") {
                                Task { await model.saveIdentity(name: name, email: email) }
                            }
                            .disabled(name.trimmingCharacters(in: .whitespaces).isEmpty)
                            if model.savedIdentity {
                                Text("Saved").font(.system(size: 11.5))
                                    .foregroundStyle(.green)
                            }
                        }
                    }
                }

                if model.allDone {
                    HStack(spacing: 8) {
                        Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                        Text("All set.").font(.system(size: 13, weight: .medium))
                        Spacer()
                        Button("Continue") { onReady() }.buttonStyle(.borderedProminent)
                    }
                } else {
                    Text("The remaining steps need a password or a browser, so they "
                         + "run in Terminal where they work properly. Come back and "
                         + "press Re-check when it finishes.")
                        .font(.system(size: 11.5)).foregroundStyle(.tertiary)
                        .fixedSize(horizontal: false, vertical: true)
                    HStack {
                        Button("Run setup in Terminal") {
                            model.runSetupInTerminal(name: name, email: email)
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(model.missing.contains(where: { $0.id == "identity" })
                                  && (name.isEmpty || email.isEmpty))
                        Button(model.checking ? "Checking…" : "Re-check") {
                            Task { await model.refresh() }
                        }
                        .disabled(model.checking)
                        Spacer()
                    }
                    if model.openedTerminal {
                        Text("Terminal is open. Finish there, then press Re-check.")
                            .font(.system(size: 11.5)).foregroundStyle(.secondary)
                    }
                }
            }
            .padding(20)
        }
        .task {
            model.repoSlug = (store.catalog?.store.repository ?? "")
                .replacingOccurrences(of: "https://github.com/", with: "")
            await model.refresh()
            // Start from whatever git already says, so the fields show the name
            // that would actually be used rather than an empty box.
            if name.isEmpty { name = model.gitName }
            if email.isEmpty { email = model.gitEmail }
        }
    }
}
