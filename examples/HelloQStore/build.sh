#!/bin/sh
# Build HelloQStore.app. Stands in for whatever your real build produces
# (xcodebuild -exportArchive, swift build, etc.) - qstore only needs a .app.
set -eu
cd "$(dirname "$0")"

VERSION="${1:-1.0.0}"
BUILD="${2:-1}"
APP="build/HelloQStore.app"

rm -rf build && mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"

swiftc -O -o "$APP/Contents/MacOS/HelloQStore" main.swift

# SUFeedURL and SUPublicEDKey are the two keys Sparkle reads. The public key
# is printed by `qstore keygen` and is the same for every app in the store.
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0">
<dict>
    <key>CFBundleName</key>              <string>HelloQStore</string>
    <key>CFBundleDisplayName</key>       <string>Hello QStore</string>
    <key>CFBundleExecutable</key>        <string>HelloQStore</string>
    <key>CFBundleIdentifier</key>        <string>com.qburst.helloqstore</string>
    <key>CFBundlePackageType</key>       <string>APPL</string>
    <key>CFBundleShortVersionString</key><string>${VERSION}</string>
    <key>CFBundleVersion</key>           <string>${BUILD}</string>
    <key>LSMinimumSystemVersion</key>    <string>12.0</string>
    <key>NSHighResolutionCapable</key>   <true/>
    <key>SUFeedURL</key>                 <string>QSTORE_FEED_URL</string>
    <key>SUPublicEDKey</key>             <string>QSTORE_PUBLIC_KEY</string>
    <key>SUEnableAutomaticChecks</key>   <true/>
</dict>
</plist>
PLIST

echo "built $APP ($VERSION build $BUILD)"
