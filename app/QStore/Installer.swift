import Foundation

/// Downloads, verifies and installs an app.
///
/// This is the whole reason QStore.app exists. A browser download would carry
/// com.apple.quarantine, and Gatekeeper then refuses to open an app Apple has
/// never notarized. URLSession does not set that attribute, and the app strips
/// any stray attributes anyway - so an install through here opens on the first
/// double-click with no System Settings detour.
enum InstallerError: LocalizedError {
    case badURL(String)
    case download(String)
    case checksum(expected: String, actual: String)
    case unpack(String)
    case noBundle
    case install(String)

    var errorDescription: String? {
        switch self {
        case .badURL(let u):        return "That download URL is not valid: \(u)"
        case .download(let m):      return "Download failed. \(m)"
        case .checksum(let e, let a):
            return "Checksum mismatch — refusing to install.\nExpected \(e.prefix(16))…, got \(a.prefix(16))…"
        case .unpack(let m):        return "Could not unpack the archive. \(m)"
        case .noBundle:             return "No .app was found inside the archive."
        case .install(let m):       return "Could not install. \(m)"
        }
    }
}

struct Installer {
    var installRoot: String

    /// Remove staging folders left by an install that never finished. Each is a
    /// full copy of an app, so a few interrupted updates is real disk space.
    static func clearStaleStaging() {
        let tmp = URL(fileURLWithPath: NSTemporaryDirectory())
        guard let entries = try? FileManager.default.contentsOfDirectory(
            at: tmp, includingPropertiesForKeys: [.contentModificationDateKey]) else { return }
        let cutoff = Date().addingTimeInterval(-3600)
        for entry in entries where entry.lastPathComponent.hasPrefix("qstore-") {
            let modified = (try? entry.resourceValues(forKeys: [.contentModificationDateKey]))?
                .contentModificationDate ?? .distantPast
            if modified < cutoff {
                try? FileManager.default.removeItem(at: entry)
            }
        }
    }

    /// Download, verify and unpack. The caller owns `stagedRoot` and must remove
    /// it; a self-update hands it to a helper that outlives this process.
    func stage(release: Release,
               progress: @escaping (Double) -> Void,
               status: @escaping (String) -> Void) async throws -> (bundle: URL, stagedRoot: URL) {
        guard let url = URL(string: release.url) else {
            throw InstallerError.badURL(release.url)
        }

        status("Downloading…")
        let data = try await download(url: url, progress: progress)

        status("Verifying…")
        let actual = sha256Hex(data)
        guard actual == release.sha256 else {
            throw InstallerError.checksum(expected: release.sha256, actual: actual)
        }

        let work = URL(fileURLWithPath: NSTemporaryDirectory())
            .appendingPathComponent("qstore-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: work, withIntermediateDirectories: true)

        let zip = work.appendingPathComponent("app.zip")
        try data.write(to: zip)

        status("Unpacking…")
        let unpacked = work.appendingPathComponent("out")
        try FileManager.default.createDirectory(at: unpacked, withIntermediateDirectories: true)
        // ditto, not unzip: it is the only extractor that reliably preserves
        // symlinks and the code signature inside a .app bundle.
        try shell("/usr/bin/ditto", ["-x", "-k", zip.path, unpacked.path],
                  wrap: InstallerError.unpack)

        guard let bundle = findBundle(in: unpacked) else { throw InstallerError.noBundle }

        // Strip quarantine before the bundle ever reaches /Applications.
        _ = try? shell("/usr/bin/xattr", ["-cr", bundle.path], wrap: InstallerError.install)
        return (bundle, work)
    }

    func targetPath(for bundle: URL) -> URL {
        URL(fileURLWithPath: installRoot).appendingPathComponent(bundle.lastPathComponent)
    }

    /// Hands the replace to a detached script that waits for this process to
    /// exit first. A running app cannot quit itself and then finish copying over
    /// its own bundle - which is exactly what made the client vanish mid-update.
    func handOffSelfUpdate(staged: URL, stagedRoot: URL, target: URL) throws {
        let script = stagedRoot.appendingPathComponent("finish-update.sh")
        let body = """
        #!/bin/sh
        # Wait for QStore to exit, swap the bundle, reopen it, clean up.
        while kill -0 \(ProcessInfo.processInfo.processIdentifier) 2>/dev/null; do
            sleep 0.2
        done
        /bin/rm -rf "\(target.path)"
        /usr/bin/ditto "\(staged.path)" "\(target.path)"
        /usr/bin/xattr -cr "\(target.path)" 2>/dev/null
        /usr/bin/open "\(target.path)"
        /bin/rm -rf "\(stagedRoot.path)"
        """
        try body.write(to: script, atomically: true, encoding: .utf8)
        try FileManager.default.setAttributes(
            [.posixPermissions: 0o755], ofItemAtPath: script.path)

        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/bin/sh")
        process.arguments = [script.path]
        try process.run()   // deliberately not waited on
    }

    func install(release: Release,
                 progress: @escaping (Double) -> Void,
                 status: @escaping (String) -> Void) async throws -> String {
        let (bundle, work) = try await stage(release: release, progress: progress,
                                             status: status)
        defer { try? FileManager.default.removeItem(at: work) }
        let target = targetPath(for: bundle)

        status("Installing…")
        if FileManager.default.fileExists(atPath: target.path) {
            // Quit a running copy first, or the replace fails mid-write.
            if let bundleId = bundleIdentifier(of: target) {
                quit(bundleId: bundleId)
            }
            guard FileManager.default.isWritableFile(atPath: target.path) else {
                throw InstallerError.install(
                    "\(target.path) is not writable by your account.")
            }
            try FileManager.default.removeItem(at: target)
        }
        guard FileManager.default.isWritableFile(atPath: installRoot) else {
            throw InstallerError.install("\(installRoot) is not writable by your account.")
        }
        try shell("/usr/bin/ditto", [bundle.path, target.path],
                  wrap: InstallerError.install)
        _ = try? shell("/usr/bin/xattr", ["-cr", target.path], wrap: InstallerError.install)

        // Register so Spotlight and "Open With" see it straight away.
        _ = try? shell(
            "/System/Library/Frameworks/CoreServices.framework/Frameworks/LaunchServices.framework/Support/lsregister",
            ["-f", target.path], wrap: InstallerError.install)

        return target.path
    }

    // MARK: - pieces

    private func download(url: URL,
                          progress: @escaping (Double) -> Void) async throws -> Data {
        let (bytes, response) = try await URLSession.shared.bytes(from: url)
        if let http = response as? HTTPURLResponse, http.statusCode != 200 {
            throw InstallerError.download("The store returned HTTP \(http.statusCode).")
        }
        let expected = response.expectedContentLength
        var data = Data()
        if expected > 0 { data.reserveCapacity(Int(expected)) }
        var lastReported = 0.0
        for try await byte in bytes {
            data.append(byte)
            if expected > 0 {
                let fraction = Double(data.count) / Double(expected)
                if fraction - lastReported > 0.01 {
                    lastReported = fraction
                    progress(fraction)
                }
            }
        }
        progress(1)
        return data
    }

    private func findBundle(in root: URL) -> URL? {
        let fm = FileManager.default
        guard let entries = try? fm.contentsOfDirectory(
            at: root, includingPropertiesForKeys: nil) else { return nil }
        if let direct = entries.first(where: { $0.pathExtension == "app" }) { return direct }
        for entry in entries {
            if let nested = try? fm.contentsOfDirectory(at: entry, includingPropertiesForKeys: nil),
               let found = nested.first(where: { $0.pathExtension == "app" }) {
                return found
            }
        }
        return nil
    }

    private func bundleIdentifier(of app: URL) -> String? {
        let plist = app.appendingPathComponent("Contents/Info.plist").path
        return (NSDictionary(contentsOfFile: plist)?["CFBundleIdentifier"]) as? String
    }

    private func quit(bundleId: String) {
        let script = "quit app id \"\(bundleId)\""
        _ = try? shell("/usr/bin/osascript", ["-e", script], wrap: InstallerError.install)
        Thread.sleep(forTimeInterval: 1.5)
    }

    @discardableResult
    private func shell(_ launchPath: String, _ args: [String],
                       wrap: (String) -> InstallerError) throws -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: launchPath)
        process.arguments = args
        let pipe = Pipe()
        process.standardError = pipe
        process.standardOutput = pipe
        try process.run()
        let out = pipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()
        let text = String(data: out, encoding: .utf8) ?? ""
        if process.terminationStatus != 0 {
            throw wrap(text.trimmingCharacters(in: .whitespacesAndNewlines))
        }
        return text
    }
}

// MARK: - SHA-256 without importing CryptoKit, so this builds on older SDKs too.

import CommonCrypto

func sha256Hex(_ data: Data) -> String {
    var digest = [UInt8](repeating: 0, count: Int(CC_SHA256_DIGEST_LENGTH))
    data.withUnsafeBytes { buffer in
        _ = CC_SHA256(buffer.baseAddress, CC_LONG(data.count), &digest)
    }
    return digest.map { String(format: "%02x", $0) }.joined()
}
