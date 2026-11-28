#!/bin/zsh
set -e
cd "$(dirname "$0")"
APP=build/CleanSlate.app
rm -rf "$APP"
mkdir -p "$APP/Contents/MacOS" "$APP/Contents/Resources"
[ -f icon/AppIcon.icns ] || { swift icon/make_icon.swift && iconutil -c icns icon/AppIcon.iconset -o icon/AppIcon.icns; }
swiftc -O -swift-version 5 -target arm64-apple-macos14 main.swift -o "$APP/Contents/MacOS/CleanSlate"
cat > "$APP/Contents/Info.plist" <<'EOF'
<?xml version="1.0" encoding="UTF-8"?>
<!DOCTYPE plist PUBLIC "-//Apple//DTD PLIST 1.0//EN" "http://www.apple.com/DTDs/PropertyList-1.0.dtd">
<plist version="1.0"><dict>
  <key>CFBundleName</key><string>CleanSlate</string>
  <key>CFBundleDisplayName</key><string>CleanSlate</string>
  <key>CFBundleIdentifier</key><string>local.cleanslate.app</string>
  <key>CFBundleExecutable</key><string>CleanSlate</string>
  <key>CFBundlePackageType</key><string>APPL</string>
  <key>CFBundleShortVersionString</key><string>1.0</string>
  <key>CFBundleVersion</key><string>1</string>
  <key>LSMinimumSystemVersion</key><string>14.0</string>
  <key>CFBundleIconFile</key><string>AppIcon</string>
  <key>NSHighResolutionCapable</key><true/>
</dict></plist>
EOF
cp icon/AppIcon.icns "$APP/Contents/Resources/AppIcon.icns"
codesign --force --sign - "$APP"
echo "Built $APP"
