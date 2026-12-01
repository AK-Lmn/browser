#!/bin/sh
set -e
cd "$(dirname "$0")"
mkdir -p build/browser.app/Contents/MacOS
swiftc -O *.swift -Xlinker -weak_framework -Xlinker Translation -o build/browser.app/Contents/MacOS/browser
# version keys for the Updates popover: version from package.json, build = git short sha
VER=$(sed -n 's/.*"version": *"\([^"]*\)".*/\1/p' ../package.json | head -1); VER=${VER:-0.0.0}
SHA=$(git -C .. rev-parse --short HEAD 2>/dev/null || echo local)
mkdir -p build/browser.app/Contents/Resources
# interface languages: validate, then copy the catalogs (i18n/*.json) into the bundle so they travel with the app
[ -x ~/.bun/bin/bun ] && ~/.bun/bin/bun i18n/check.ts
rm -rf build/browser.app/Contents/Resources/i18n; mkdir -p build/browser.app/Contents/Resources/i18n
cp i18n/*.json build/browser.app/Contents/Resources/i18n/
[ -d Resources ] && cp -R Resources/. build/browser.app/Contents/Resources/ || true
cat > build/browser.app/Contents/Info.plist <<P
<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict>
<key>CFBundleDevelopmentRegion</key><string>en</string><key>CFBundleAllowMixedLocalizations</key><true/>
<key>CFBundleName</key><string>browser</string><key>CFBundleExecutable</key><string>browser</string>
<key>CFBundleShortVersionString</key><string>$VER</string><key>CFBundleVersion</key><string>$SHA</string>
<key>CFBundleIdentifier</key><string>si.flisk.browser</string><key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleURLTypes</key><array><dict><key>CFBundleURLName</key><string>si.flisk.browser</string><key>CFBundleURLSchemes</key><array><string>flisk-browser</string></array></dict></array>
<key>NSAppTransportSecurity</key><dict><key>NSAllowsArbitraryLoads</key><true/></dict>
</dict></plist>
P
echo built mac/build/browser.app
