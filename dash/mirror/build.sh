#!/bin/zsh
# Builds MirrorCam.app into ~/Applications. Rebuilding changes its signature, so
# macOS asks for the screen-recording permission again; rebuild only when needed.
set -e
cd "$(dirname "$0")"
mkdir -p build
swiftc -O -target arm64-apple-macos14.0 main.swift -o build/MirrorCam 2>&1 | grep -v "^$" || true
[ -x build/MirrorCam ] || exit 1
APP="$HOME/Applications/MirrorCam.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS"
cp build/MirrorCam "$APP/Contents/MacOS/MirrorCam"
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleName</key><string>MirrorCam</string>
<key>CFBundleIdentifier</key><string>org.pxngarage.mirrorcam</string>
<key>CFBundleExecutable</key><string>MirrorCam</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>0.1</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>LSUIElement</key><true/>
</dict></plist>
PLIST
codesign --force -s - "$APP"
echo "built $APP"
