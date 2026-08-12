import Foundation
import SwiftUI
import AppKit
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

    /// Switch it on once, by itself, the first time this version runs.
    ///
    /// Only once. If someone later turns the login item off in System Settings,
    /// or denies notifications, that sticks - re-enabling it on every launch
    /// would be an app arguing with the person using it.
    static func enableOnceByDefault() {
        let key = "QStoreAutoEnabled"
        guard !UserDefaults.standard.bool(forKey: key) else { return }
        UserDefaults.standard.set(true, forKey: key)

        enabled = true
        setLoginItem(true)
    }

    /// Registered against the bundled helper rather than a path, so it keeps
    /// working after the store replaces itself during a self-update.
    ///
    /// launchd starts it at the next login. It cannot be started before then:
    /// apps in Contents/Library/LoginItems carry a launch constraint, and macOS
    /// kills anything that tries to start one by other means.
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

    static var isHelperRunning: Bool {
        NSWorkspace.shared.runningApplications
            .contains { $0.bundleIdentifier == helperId }
    }

    static func stopHelper() {
        for app in NSWorkspace.shared.runningApplications
        where app.bundleIdentifier == helperId {
            app.terminate()
        }
    }
}
