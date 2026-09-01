#!/bin/sh
# Build QStore.app - the native client.
#
# Its whole job is to install without the browser: URLSession does not attach
# com.apple.quarantine, so an app installed through here opens on the first
# double-click with no System Settings detour.
set -eu
cd "$(dirname "$0")"

# APP_VERSION / APP_BUILD is the convention every app in this store follows, so
# `qstore release` can set the version. Positional args still work for anyone
# calling this directly.
VERSION="${APP_VERSION:-${1:-1.0.0}}"
# CFBundleVersion is the version, not a timestamp. macOS omits the parenthetical
# in the About panel when the two match, so it reads "Version 2.0" rather than
# "Version 2.0 (2608130718)" - a ten-digit number nobody can use.
#
# Safe here because QStore is not a Sparkle app: it compares marketing versions
# to decide whether to update itself. Apps that do use Sparkle should keep the
# timestamp, which is what the setup prompt still tells them.
BUILD="${APP_BUILD:-${2:-$VERSION}}"
STORE_URL="${QSTORE_BASE_URL:-https://qstore.pages.dev}"
PUBKEY="${QSTORE_PUBLIC_KEY:-$(cat ../../keys/sparkle_ed_public_key 2>/dev/null || echo '')}"

APP="build/QStore.app"
rm -rf build && mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

echo "Compiling…"
swiftc -O -parse-as-library \
    -target arm64-apple-macos13.0 \
    -o "$APP/Contents/MacOS/QStore" \
    Model.swift Theme.swift RichPaste.swift Diagnostics.swift Updates.swift Installer.swift DetailView.swift SetupView.swift MarkPath.swift PublishProgress.swift PublishView.swift main.swift

# The store's own logo, reused as the app icon.
if [ -f ../../Logo/Dark.png ]; then
    mkdir -p /tmp/qstore.iconset
    for s in 16 32 64 128 256 512; do
        sips -z $s $s ../../Logo/Dark.png --out "/tmp/qstore.iconset/icon_${s}x${s}.png" >/dev/null 2>&1
    done
    cp /tmp/qstore.iconset/icon_512x512.png /tmp/qstore.iconset/icon_512x512@2x.png 2>/dev/null || true
    iconutil -c icns /tmp/qstore.iconset -o "$APP/Contents/Resources/QStore.icns" 2>/dev/null || true
    rm -rf /tmp/qstore.iconset
fi

cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key>              <string>QStore</string>
    <key>CFBundleDisplayName</key>       <string>QStore</string>
    <key>CFBundleExecutable</key>        <string>QStore</string>
    <key>CFBundleIdentifier</key>        <string>com.qburst.qstore</string>
    <key>CFBundlePackageType</key>       <string>APPL</string>
    <key>CFBundleShortVersionString</key><string>${VERSION}</string>
    <key>CFBundleVersion</key>           <string>${BUILD}</string>
    <key>CFBundleIconFile</key>          <string>QStore</string>
    <key>LSMinimumSystemVersion</key>    <string>13.0</string>
    <key>NSHighResolutionCapable</key>   <true/>

    <!-- The line under the version in the standard About panel. AppKit reads
         this key by itself, so there is no About screen of our own. -->
    <key>NSHumanReadableCopyright</key>
    <string>An initiative by Amjad VK, Product Designer at QBurst</string>

    <!-- Which store this client talks to. -->
    <key>QStoreBaseURL</key>             <string>${STORE_URL}</string>

    <!-- Lets the website hand off to this app: qstore://install/<app-id> -->
    <key>CFBundleURLTypes</key>
    <array>
        <dict>
            <key>CFBundleURLName</key>    <string>QStore</string>
            <key>CFBundleURLSchemes</key> <array><string>qstore</string></array>
        </dict>
    </array>

    <!-- No Sparkle keys: the client is not linked against Sparkle. It updates
         itself through the store, handing the bundle swap to a helper script. -->
</dict>
</plist>
PLIST

# The background updater, a separate app inside this one.
#
# Separate because the two want opposite things from macOS: the store is an
# ordinary app with a Dock icon and a menu bar, while this must have neither.
# Making one app switch between the two was unreliable - the store's window
# vanished the next time focus changed - so they are two processes.
HELPER="$APP/Contents/Library/LoginItems/QStore Updater.app"
mkdir -p "$HELPER/Contents/MacOS"

swiftc -O -parse-as-library \
    -target arm64-apple-macos13.0 \
    -o "$HELPER/Contents/MacOS/QStore Updater" \
    Updater/main.swift

cat > "$HELPER/Contents/Info.plist" <<HPLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key>              <string>QStore Updater</string>
    <!-- What macOS shows on the notification and in System Settings. The store
         is what people know; "QStore Updater" would look like a stray process. -->
    <key>CFBundleDisplayName</key>       <string>QStore</string>
    <key>CFBundleExecutable</key>        <string>QStore Updater</string>
    <key>CFBundleIdentifier</key>        <string>com.qburst.qstore.updater</string>
    <key>CFBundlePackageType</key>       <string>APPL</string>
    <key>CFBundleShortVersionString</key><string>${VERSION}</string>
    <key>CFBundleVersion</key>           <string>${BUILD}</string>
    <key>LSMinimumSystemVersion</key>    <string>13.0</string>
    <key>QStoreBaseURL</key>             <string>${STORE_URL}</string>

    <!-- No Dock icon, no menu bar, nothing in the app switcher. -->
    <key>LSUIElement</key>               <true/>
    <key>LSBackgroundOnly</key>          <false/>
</dict>
</plist>
HPLIST

# Nested code is signed before the app that contains it: the outer signature
# seals this bundle, so signing it afterwards would invalidate the outer one.
codesign --force --sign - "$HELPER"

# Sign the bundle, last, once everything is in place - a signature seals the
# contents, so anything added afterwards invalidates it.
#
# swiftc leaves the executable linker-signed, which is not the same as a signed
# bundle: there is no _CodeSignature/CodeResources, so `codesign -v` reports
# "code has no resources but signature indicates they must be present" and the
# preflight rejects it. Publishing happened to sign it on the way past, which
# hid this for eleven releases.
#
# No --options runtime, ever. Hardened runtime turns on library validation,
# which an ad-hoc signature cannot satisfy for embedded frameworks. That is what
# shipped Clonix 1.1 broken to everyone.
codesign --force --sign - "$APP"

echo "built $APP  ($VERSION build $BUILD, store: $STORE_URL)"
