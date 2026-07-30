# In-app updates with Sparkle

Sparkle is the standard macOS update framework. It does not involve Apple, and
it works on apps that have never been notarized — which is exactly our case.

The install command handles the *first* install. Sparkle handles every install
after that, and because Sparkle downloads with its own networking stack rather
than a browser, updates never acquire the `com.apple.quarantine` tag. **Users
see no prompt on update, ever.** The one-time Gatekeeper question is avoided by
the installer; there is no recurring cost.

---

## 1. Add the framework

Swift Package Manager, in Xcode: **File › Add Package Dependencies**

```
https://github.com/sparkle-project/Sparkle
```

Add `Sparkle` to your app target's frameworks.

## 2. Two keys in `Info.plist`

```xml
<key>SUFeedURL</key>
<string>http://192.168.0.120:8000/apps/notes/appcast.xml</string>

<key>SUPublicEDKey</key>
<string>M0oJuHc4OHLR+GvxbI8oOsFmXaA2+gJBgJ6knI2cXzU=</string>

<key>SUEnableAutomaticChecks</key>
<true/>
```

- `SUFeedURL` — printed by `qstore publish` for each app.
- `SUPublicEDKey` — printed by `qstore keygen`. **The same value for every app
  in the store.** Run `./bin/qstore info` to see it again.

This key is the load-bearing part. Sparkle refuses an update whose Ed25519
signature does not verify against it, so a swapped archive on the server cannot
become an installed app. That is the replacement for Apple's notarization
guarantee, and for our purposes it is a stronger one — the key is ours.

## 3. Ten lines of Swift

```swift
import Sparkle

@main
struct NotesApp: App {
    private let updater = SPUStandardUpdaterController(
        startingUpdater: true,
        updaterDelegate: nil,
        userDriverDelegate: nil
    )

    var body: some Scene {
        WindowGroup { ContentView() }
            .commands {
                CommandGroup(after: .appInfo) {
                    Button("Check for Updates…") {
                        updater.checkForUpdates(nil)
                    }
                }
            }
    }
}
```

For AppKit, hold the same `SPUStandardUpdaterController` on your `AppDelegate`
and point a menu item at `checkForUpdates(_:)`.

## 4. Publish two builds and watch it work

```bash
./bin/qstore publish --app notes --bundle ~/build/Notes.app   # 1.0.0
```

Bump `CFBundleVersion`, rebuild, then:

```bash
./bin/qstore publish --app notes --bundle ~/build/Notes.app   # 1.1.0
```

Launch the 1.0.0 copy. Sparkle reads the appcast, sees a higher
`sparkle:version`, verifies the signature, and offers the update.

---

## Notes and gotchas

**HTTP is fine on the LAN, but you must say so.** Sparkle expects HTTPS. Over
plain `http://` on an office network, add to `Info.plist`:

```xml
<key>NSAppTransportSecurity</key>
<dict>
    <key>NSExceptionDomains</key>
    <dict>
        <key>192.168.0.120</key>
        <dict>
            <key>NSExceptionAllowsInsecureHTTPLoads</key>
            <true/>
        </dict>
    </dict>
</dict>
```

Note that this pins an IP into every app, and the exception has to be edited and
re-shipped if the host's address changes. Two ways out, both better:

- give the host a DNS name on your network and except that name instead, or
- host over HTTPS (Cloudflare Pages, GitHub Pages — both free) and delete the
  exception entirely.

See [HOSTING.md](HOSTING.md). The Ed25519 signature is what actually protects
the update; HTTPS protects the *catalog* from being rewritten in transit, which
still matters on a shared network.

**`sparkle:version` must increase.** Sparkle compares `CFBundleVersion`, not the
marketing version. Bump it on every build — `1.1.0` with `CFBundleVersion` stuck
at `1` will not be offered as an update.

**Sandboxed apps need extra setup.** A sandboxed app requires Sparkle's XPC
installer services (`SUEnableInstallerLauncherService`, plus the
`com.apple.security.temporary-exception` entitlements described in Sparkle's
sandboxing guide). Non-sandboxed apps need none of it. Internal tools are
usually not sandboxed, so this rarely comes up.

**Don't rotate the signing key casually.** Apps in the field trust exactly the
key baked into their bundle. Replacing it orphans every installed copy — they
will reject all future updates and need a manual reinstall from the store.
`qstore keygen` refuses to overwrite without `--force` for this reason.
