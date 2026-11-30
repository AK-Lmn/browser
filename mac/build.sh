#!/bin/sh
set -e
cd "$(dirname "$0")"
mkdir -p build/browser.app/Contents/MacOS
swiftc -O Browser.swift -o build/browser.app/Contents/MacOS/browser
cat > build/browser.app/Contents/Info.plist <<P
<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict>
<key>CFBundleName</key><string>browser</string><key>CFBundleExecutable</key><string>browser</string>
<key>CFBundleIdentifier</key><string>si.flisk.browser</string><key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleURLTypes</key><array><dict><key>CFBundleURLName</key><string>si.flisk.browser</string><key>CFBundleURLSchemes</key><array><string>flisk-browser</string></array></dict></array>
<key>NSAppTransportSecurity</key><dict><key>NSAllowsArbitraryLoads</key><true/></dict>
</dict></plist>
P
echo built mac/build/browser.app
