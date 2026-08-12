import Foundation
import SwiftUI
import AppKit
import UserNotifications
import ServiceManagement

/// Turning background update notifications on and off.
///
/// The watching itself is done by "QStore Updater", a separate app inside this
/// one: no Dock icon, no menu bar, nothing in the app switcher. This file only
/// registers it as a login item and asks macOS for permission to notify.
///
/// Polling, not push. Real push needs APNs and a paid Apple account, which is
/// the one thing the whole store exists to avoid. From the outside there is no
/// difference: a notification arrives when an app you have gets a new version.
enum UpdateNotifications {
    static let helperId = "com.qburst.qstore.updater"

    static var enabled: Bool {
        get { UserDefaults.standard.bool(forKey: "QStoreBackgroundChecks") }
        set { UserDefaults.standard.set(newValue, forKey: "QStoreBackgroundChecks") }
    }

    /// Asked for only when someone turns this on. Prompting the first time
    /// somebody opens a store they came to browse is how an app teaches people
    /// to press Don't Allow.
    static func requestPermission() async -> Bool {
        await withCheckedContinuation { continuation in
            UNUserNotificationCenter.current()
                .requestAuthorization(options: [.alert, .sound]) { granted, _ in
                    continuation.resume(returning: granted)
                }
        }
    }

    /// Registered against the bundled helper rather than a path, so it keeps
    /// working after the store replaces itself during a self-update.
    @discardableResult
    static func setLoginItem(_ on: Bool) -> String? {
        let service = SMAppService.loginItem(identifier: helperId)
        do {
            if on {
                if service.status != .enabled { try service.register() }
            } else if service.status == .enabled {
                try service.unregister()
            }
            return nil
        } catch {
            return error.localizedDescription
        }
    }

    /// Start it now, so turning this on does not mean waiting for a reboot to
    /// find out whether it works.
    static func launchHelperNow() {
        let helper = Bundle.main.bundleURL
            .appendingPathComponent("Contents/Library/LoginItems/QStore Updater.app")
        guard FileManager.default.fileExists(atPath: helper.path) else { return }
        let config = NSWorkspace.OpenConfiguration()
        config.activates = false
        NSWorkspace.shared.openApplication(at: helper, configuration: config)
    }

    static func stopHelper() {
        for app in NSWorkspace.shared.runningApplications
        where app.bundleIdentifier == helperId {
            app.terminate()
        }
    }
}

/// One control: a bell in the toolbar.
struct NotifyToggle: View {
    @State private var on = UpdateNotifications.enabled
    @State private var problem: String?

    var body: some View {
        Button {
            Task { await toggle() }
        } label: {
            Image(systemName: on ? "bell.fill" : "bell")
        }
        .help(on
              ? "Update notifications are on. QStore checks quietly in the background."
              : "Tell me when an app I have installed has a new version")
        .alert("Could not turn notifications on",
               isPresented: .init(get: { problem != nil },
                                  set: { if !$0 { problem = nil } })) {
            Button("OK", role: .cancel) {}
        } message: { Text(problem ?? "") }
    }

    private func toggle() async {
        if on {
            UpdateNotifications.enabled = false
            UpdateNotifications.setLoginItem(false)
            UpdateNotifications.stopHelper()
            on = false
            return
        }

        guard await UpdateNotifications.requestPermission() else {
            problem = "macOS did not grant permission. You can allow it under "
                + "System Settings › Notifications › QStore Updater, then try again."
            return
        }
        if let error = UpdateNotifications.setLoginItem(true) {
            problem = "QStore could not add its updater as a login item: \(error)"
            return
        }
        UpdateNotifications.enabled = true
        UpdateNotifications.launchHelperNow()
        on = true
    }
}
