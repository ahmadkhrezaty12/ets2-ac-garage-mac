#!/bin/zsh
# Build الكراج.app into ~/Applications.
set -e
cd "$(dirname "$0")"
swiftc -O -parse-as-library -target arm64-apple-macos14.0 Sources/*.swift -o build/Garage
APP="$HOME/Applications/الكراج.app"
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
cp build/Garage "$APP/Contents/MacOS/Garage"
cp icon/Garage.icns "$APP/Contents/Resources/Garage.icns"
cat > "$APP/Contents/Info.plist" <<PLIST
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
<key>CFBundleName</key><string>الكراج</string>
<key>CFBundleDisplayName</key><string>الكراج</string>
<key>CFBundleIdentifier</key><string>org.pxngarage.garage</string>
<key>CFBundleExecutable</key><string>Garage</string>
<key>CFBundleIconFile</key><string>Garage</string>
<key>CFBundlePackageType</key><string>APPL</string>
<key>CFBundleShortVersionString</key><string>0.4</string>
<key>LSMinimumSystemVersion</key><string>14.0</string>
<key>NSHighResolutionCapable</key><true/>
<key>CFBundleDevelopmentRegion</key><string>ar</string>
</dict></plist>
PLIST
# Sign with the local "Garage Local" certificate when it exists, so macOS
# remembers the Documents permission across rebuilds (an ad-hoc signature
# changes every build and macOS asks again each time).
if security find-identity -p codesigning 2>/dev/null | grep -q '"Garage Local"'; then
	codesign --force -s "Garage Local" "$APP"
else
	codesign --force -s - "$APP"
fi
touch "$APP"
echo "built $APP"
